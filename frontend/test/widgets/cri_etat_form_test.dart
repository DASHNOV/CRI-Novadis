import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novadis_cri/core/network/dio_provider.dart';
import 'package:novadis_cri/core/storage/storage_service.dart';
import 'package:novadis_cri/data/local/app_database.dart';
import 'package:novadis_cri/data/local/tables/cri_projet_table.dart';
import 'package:novadis_cri/data/local/tables/cri_service_table.dart';
import 'package:novadis_cri/data/models/cri_projet_model.dart';
import 'package:novadis_cri/data/models/cri_service_model.dart';
import 'package:novadis_cri/data/models/site_model.dart';
import 'package:novadis_cri/data/repositories/cri_remote_repository.dart';
import 'package:novadis_cri/features/cri_form/controllers/cri_projet_controller.dart';
import 'package:novadis_cri/features/cri_form/controllers/cri_service_controller.dart';
import 'package:novadis_cri/features/cri_form/pages/cri_projet_form_page.dart';
import 'package:novadis_cri/features/cri_form/pages/cri_service_form_page.dart';

/// Étape Validation : état du service (Terminée / À suivre) et avancement du
/// projet (En cours / Terminé). Un champ lu par les statistiques doit rester
/// saisissable (incident du 27/04/2026, commit 78cf408).

class _FakeDb implements AppDatabase {
  @override
  Future<CriService?> getCriServiceById(String id) async => null;
  @override
  Future<CriProjet?> getCriProjetById(String id) async => null;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeRemote implements CriRemoteRepository {
  _FakeRemote(this.cri);
  final dynamic cri;

  @override
  Future<dynamic> fetchCriById(String id) async => cri;
  @override
  Future<List<String>> searchClients(String query) async => [];
  @override
  Future<List<SiteModel>> searchSitesFromDatabase(String query) async => [];
  @override
  Future<List<String>> getTechnicians() async => [];
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeStorage extends StorageService {
  @override
  Future<String?> getUserName() async => 'Testeur';
}

Future<ProviderContainer> _pump(WidgetTester tester, Widget page, {dynamic cri}) async {
  tester.view.physicalSize = const Size(1400, 6000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final container = ProviderContainer(overrides: [
    appDatabaseProvider.overrideWithValue(_FakeDb()),
    criRemoteRepositoryProvider.overrideWithValue(_FakeRemote(cri)),
    dioProvider.overrideWithValue(Dio()),
    storageServiceProvider.overrideWithValue(_FakeStorage()),
  ]);
  addTearDown(container.dispose);
  await tester.pumpWidget(UncontrolledProviderScope(
    container: container,
    child: MaterialApp(home: page),
  ));
  await tester.pumpAndSettle();
  return container;
}

ChoiceChip _chip(WidgetTester tester, String key) =>
    tester.widget<ChoiceChip>(find.byKey(ValueKey(key), skipOffstage: false));

/// Toutes les étapes sont dans l'arbre (Stepper vertical) : la puce est
/// actionnée par son callback, sans remplir les étapes précédentes.
Future<void> _select(WidgetTester tester, String key) async {
  final chip = _chip(tester, key);
  expect(chip.onSelected, isNotNull, reason: '$key doit être saisissable');
  chip.onSelected!(!chip.selected);
  await tester.pumpAndSettle();
}

String _fieldText(WidgetTester tester, String hint) => tester
    .widget<TextField>(find.byWidgetPredicate(
      (w) => w is TextField && w.decoration?.hintText == hint,
      skipOffstage: false,
    ))
    .controller!
    .text;

const _hintService = 'Ce qu\'il reste à faire, pièce attendue, ticket constructeur…';
const _hintProjet = 'Reste à faire côté Novadis ou installateur…';

void main() {
  testWidgets('service : Terminée par défaut, À suivre + motif, retour à Terminée', (tester) async {
    final container = await _pump(tester, const CriServiceFormPage());
    CriServiceModel cri() => container.read(criServiceFormProvider).currentCri!;

    expect(_chip(tester, 'etat-terminee').selected, isTrue);
    expect(_chip(tester, 'etat-a-suivre').selected, isFalse);
    expect(find.byKey(const ValueKey('motif-attenteClient'), skipOffstage: false), findsNothing);

    await _select(tester, 'etat-a-suivre');
    expect(cri().resolutionStatus, ResolutionStatus.aSuivre);
    expect(cri().additionalInterventionRequired, isTrue);

    await _select(tester, 'motif-attenteClient');
    expect(cri().resolutionStatus, ResolutionStatus.attenteClient);

    // Recliquer « À suivre » ne perd pas le motif.
    await _select(tester, 'etat-a-suivre');
    expect(cri().resolutionStatus, ResolutionStatus.attenteClient);

    // Motif désélectionné : reste à suivre.
    await _select(tester, 'motif-attenteClient');
    expect(cri().resolutionStatus, ResolutionStatus.aSuivre);

    await _select(tester, 'etat-terminee');
    expect(cri().resolutionStatus, ResolutionStatus.resolu);
    expect(cri().additionalInterventionRequired, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('service existant : état, motif et reste à faire relus', (tester) async {
    final existing = CriServiceModel.fromJson({
      ...CriServiceModel.empty(id: 'a', technicianName: 'Tech').toJson(),
      'resolutionStatus': 'enAttentePieces',
      'additionalInterventionRequired': true,
      'followUpComments': 'Carte mère attendue',
    });
    final container = await _pump(tester, const CriServiceFormPage(criId: 'a'), cri: existing);

    expect(_chip(tester, 'etat-a-suivre').selected, isTrue);
    expect(_chip(tester, 'motif-pieceARemplacer').selected, isTrue);
    expect(_fieldText(tester, _hintService), 'Carte mère attendue');
    expect(
      container.read(criServiceFormProvider).currentCri!.toJson()['followUpComments'],
      jsonDecode(jsonEncode(existing.toJson()))['followUpComments'],
    );
  });

  testWidgets('projet : En cours par défaut, Terminé saisissable, reste à faire', (tester) async {
    final container = await _pump(tester, const CriProjetFormPage());
    CriProjetModel cri() => container.read(criProjetFormProvider).currentCri!;

    expect(_chip(tester, 'avancement-enCours').selected, isTrue);
    await _select(tester, 'avancement-termine');
    expect(cri().projectStatus, ProjectStatus.termine);
    await _select(tester, 'avancement-enCours');
    expect(cri().projectStatus, ProjectStatus.enCours);

    final field = find.byWidgetPredicate(
      (w) => w is TextField && w.decoration?.hintText == _hintProjet,
      skipOffstage: false,
    );
    tester.widget<TextField>(field).controller!.text = 'Lever les réserves';
    await tester.pumpAndSettle();
    expect(cri().actionsToDo, 'Lever les réserves');
    expect(tester.takeException(), isNull);
  });

  testWidgets('nouveau CRI après un autre : le reste à faire précédent ne reste pas affiché', (tester) async {
    final service = CriServiceModel.empty(id: 'a', technicianName: 'Tech').copyWith(
      resolutionStatus: ResolutionStatus.aSuivre,
      followUpComments: 'Ancien reste à faire',
    );
    final container = await _pump(tester, const CriServiceFormPage(criId: 'a'), cri: service);
    expect(_fieldText(tester, _hintService), 'Ancien reste à faire');

    // Même fournisseur d'état, nouvelle page.
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: CriServiceFormPage()),
    ));
    await tester.pumpAndSettle();
    expect(_chip(tester, 'etat-terminee').selected, isTrue);
    await _select(tester, 'etat-a-suivre');
    expect(_fieldText(tester, _hintService), isEmpty);
  });

  testWidgets('nouveau projet après un autre : le reste à faire précédent ne reste pas affiché', (tester) async {
    final projet = CriProjetModel.empty(id: 'p', technicianName: 'Tech')
        .copyWith(actionsToDo: 'Ancien reste à faire');
    final container = await _pump(tester, const CriProjetFormPage(criId: 'p'), cri: projet);
    expect(_fieldText(tester, _hintProjet), 'Ancien reste à faire');

    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: CriProjetFormPage()),
    ));
    await tester.pumpAndSettle();
    expect(_fieldText(tester, _hintProjet), isEmpty);
  });
}
