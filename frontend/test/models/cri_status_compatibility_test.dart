import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novadis_cri/core/network/dio_provider.dart';
import 'package:novadis_cri/data/local/app_database.dart';
import 'package:novadis_cri/data/local/tables/cri_projet_table.dart';
import 'package:novadis_cri/data/local/tables/cri_service_table.dart';
import 'package:novadis_cri/data/models/cri_projet_model.dart';
import 'package:novadis_cri/data/models/cri_service_model.dart';
import 'package:novadis_cri/data/repositories/cri_remote_repository.dart';
import 'package:novadis_cri/services/sync_service.dart';

/// Compatibilité des états de CRI : lignes Drift et JSON écrits par une version
/// antérieure de l'app, relus, réenregistrés et synchronisés par celle-ci.

final _avant = DateTime(2026, 4, 20, 8); // résultat encore saisissable
final _apres = DateTime(2026, 11, 2, 8); // formulaire sans résultat

CriService _row(
  String status, {
  required bool aSuivre,
  DateTime? createdAt,
  bool isDraft = true,
  String? followUpComments,
}) {
  final now = createdAt ?? _apres;
  return CriService(
    id: 'cri-$status-$aSuivre',
    interventionDate: now,
    startTime: now,
    endTime: now.add(const Duration(hours: 1)),
    clientName: 'Client',
    site: 'Site',
    requestType: 'depannage',
    requestDescription: 'demande',
    actionsPerformed: 'actions',
    interventionDurationMinutes: 60,
    resolutionStatus: status,
    additionalInterventionRequired: aSuivre,
    followUpComments: followUpComments,
    devisARealiser: true,
    facturable: true,
    photos: jsonEncode(const <String>[]),
    technicianName: jsonEncode(['Tech']),
    createdAt: now,
    syncStatus: 'pending',
    isDraft: isDraft,
  );
}

class _FakeDb implements AppDatabase {
  _FakeDb(this.rows);
  final List<CriService> rows;

  @override
  Future<List<CriService>> getAllCriService() async => rows;
  @override
  Future<List<CriProjet>> getAllCriProjet() async => const [];
  @override
  Future<bool> updateCriService(CriServiceTableCompanion cri) async => true;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeRemote implements CriRemoteRepository {
  final List<CriServiceModel> saved = [];

  @override
  Future<void> saveCriService(dynamic cri) async =>
      saved.add(cri as CriServiceModel);
  @override
  Future<void> uploadPhotos(String criId, List<String> localPaths) async {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  /// (statut stocké, case) → statut lu, après et avant le 27/04/2026.
  final cases = <(String, bool), (ResolutionStatus, ResolutionStatus)>{
    ('nonResolu', false): (ResolutionStatus.resolu, ResolutionStatus.aSuivre),
    ('nonResolu', true): (ResolutionStatus.aSuivre, ResolutionStatus.aSuivre),
    ('resolu', false): (ResolutionStatus.resolu, ResolutionStatus.resolu),
    ('resolu', true): (ResolutionStatus.aSuivre, ResolutionStatus.aSuivre),
    ('partiellementResolu', false): (ResolutionStatus.aSuivre, ResolutionStatus.aSuivre),
    ('partiellementResolu', true): (ResolutionStatus.aSuivre, ResolutionStatus.aSuivre),
    ('enAttentePieces', false): (ResolutionStatus.pieceARemplacer, ResolutionStatus.pieceARemplacer),
    ('escaladeNiveau2', true): (ResolutionStatus.escaladeConstructeur, ResolutionStatus.escaladeConstructeur),
    ('valeurInconnue', true): (ResolutionStatus.aSuivre, ResolutionStatus.aSuivre),
    ('interventionAPlanifier', true): (
      ResolutionStatus.interventionAPlanifier,
      ResolutionStatus.interventionAPlanifier,
    ),
  };

  cases.forEach((input, expected) {
    final (status, box) = input;
    for (final (date, want) in [(_apres, expected.$1), (_avant, expected.$2)]) {
      test('Drift $status / à suivre $box / ${date.month}.2026 → ${want.name}', () {
        final cri = CriServiceModel.fromDb(_row(status, aSuivre: box, createdAt: date));
        expect(cri.resolutionStatus, want);
        expect(cri.additionalInterventionRequired, !want.isTerminee);

        // Rouvert puis réenregistré (local, puis serveur) : même sens.
        final local = cri.copyWith(actionsPerformed: 'relu').toDb();
        expect(local.resolutionStatus.value, want.name);
        expect(local.additionalInterventionRequired.value, !want.isTerminee);
        final remote = CriServiceModel.fromJson(
          jsonDecode(jsonEncode(cri.toJson())) as Map<String, dynamic>,
        );
        expect(remote.resolutionStatus, want);
        expect(remote.additionalInterventionRequired, !want.isTerminee);
      });

      test('JSON $status / à suivre $box / ${date.month}.2026 → ${want.name}', () {
        final json = CriServiceModel.fromDb(_row('resolu', aSuivre: false, createdAt: date)).toJson();
        for (final raw in [box, if (box) 1 else 0]) {
          final cri = CriServiceModel.fromJson({
            ...json,
            'resolutionStatus': status,
            'additionalInterventionRequired': raw,
          });
          expect(cri.resolutionStatus, want);
        }
      });
    }
  });

  test('JSON sans case ni statut : relu sans plantage', () {
    final json = CriServiceModel.fromDb(_row('resolu', aSuivre: false)).toJson();
    final bare = {...json}
      ..remove('resolutionStatus')
      ..remove('additionalInterventionRequired');
    expect(CriServiceModel.fromJson(bare).resolutionStatus, ResolutionStatus.resolu);
    // Case absente : le statut décide, comme côté API.
    expect(
      CriServiceModel.fromJson({...bare, 'resolutionStatus': 'enAttentePieces'}).resolutionStatus,
      ResolutionStatus.pieceARemplacer,
    );
  });

  test('un CRI à suivre rouvert se termine, et le reste à faire n\'est pas perdu', () {
    final cri = CriServiceModel.fromDb(
      _row('nonResolu', aSuivre: true, followUpComments: 'Commander la carte'),
    );
    final done = cri.copyWith(resolutionStatus: ResolutionStatus.resolu);
    expect(done.isTerminee, isTrue);
    expect(done.additionalInterventionRequired, isFalse);
    expect(done.followUpComments, 'Commander la carte');
    expect(done.devisARealiser, isTrue);
    expect(done.facturable, isTrue);
  });

  test('CRI en attente d\'envoi portant d\'anciennes valeurs : tous envoyés', () async {
    final remote = _FakeRemote();
    final container = ProviderContainer(overrides: [
      appDatabaseProvider.overrideWithValue(_FakeDb([
        _row('nonResolu', aSuivre: false, isDraft: false),
        _row('nonResolu', aSuivre: true, isDraft: false),
        _row('enAttentePieces', aSuivre: true, isDraft: false),
        _row('escaladeNiveau2', aSuivre: true, isDraft: false),
        _row('partiellementResolu', aSuivre: false, isDraft: false),
      ])),
      criRemoteRepositoryProvider.overrideWithValue(remote),
      dioProvider.overrideWithValue(Dio()),
    ]);
    addTearDown(container.dispose);

    expect(await container.read(syncServiceProvider).syncPendingCris(), 5);
    expect(remote.saved.map((c) => c.toJson()['resolutionStatus']), [
      'resolu', 'aSuivre', 'pieceARemplacer', 'escaladeConstructeur', 'aSuivre',
    ]);
  });

  // Nouvelle app + ancienne API : celle-ci stocke la chaîne telle quelle
  // (varchar(30)) et compte « resolu » comme résolu.
  test('valeurs envoyées : acceptées par l\'ancienne API', () {
    for (final s in ResolutionStatus.values) {
      expect(s.name.length, lessThanOrEqualTo(30));
    }
    final cri = CriServiceModel.empty(id: 'n', technicianName: 'Tech');
    expect(cri.toJson()['resolutionStatus'], 'resolu');
    expect(cri.toJson()['additionalInterventionRequired'], false);
  });

  group('Projet', () {
    CriProjetModel reread(String? status) {
      final json = CriProjetModel.empty(id: 'p', technicianName: 'Tech')
          .copyWith(actionsToDo: 'Lever les réserves')
          .toJson();
      return CriProjetModel.fromJson({
        ...jsonDecode(jsonEncode(json)) as Map<String, dynamic>,
        'projectStatus': status,
      });
    }

    test('anciennes valeurs relues puis réenregistrées sans perte', () {
      for (final (raw, expected) in [
        ('termine', ProjectStatus.termine),
        ('enCours', ProjectStatus.enCours),
        ('suspendu', ProjectStatus.enCours),
        ('enAttenteValidation', ProjectStatus.enCours),
        (null, ProjectStatus.enCours),
      ]) {
        final cri = reread(raw);
        expect(cri.projectStatus, expected, reason: '$raw');
        expect(cri.actionsToDo, 'Lever les réserves');
        expect(cri.toDb().projectStatus.value, expected.name);
        expect(cri.toJson()['projectStatus'], expected.name);
      }
    });
  });
}
