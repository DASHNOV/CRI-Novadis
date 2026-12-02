import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_form_builder/flutter_form_builder.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novadis_cri/core/network/dio_provider.dart';
import 'package:novadis_cri/core/storage/storage_service.dart';
import 'package:novadis_cri/data/local/app_database.dart';
import 'package:novadis_cri/data/models/intervention_schedule.dart';
import 'package:novadis_cri/data/models/site_model.dart';
import 'package:novadis_cri/data/repositories/cri_remote_repository.dart';
import 'package:novadis_cri/features/cri_form/controllers/cri_projet_controller.dart';
import 'package:novadis_cri/features/cri_form/controllers/cri_service_controller.dart';
import 'package:novadis_cri/features/cri_form/pages/cri_projet_form_page.dart';
import 'package:novadis_cri/features/cri_form/pages/cri_service_form_page.dart';

/// Champ « Heure fin » des formulaires : une durée nulle ou négative bloque
/// « Suivant » et l'envoi (intervention de nuit sans « plusieurs jours »).
/// Heures saisies dans les champs : indépendant de l'horloge.

class _FakeDb implements AppDatabase {
  @override
  Future<CriService?> getCriServiceById(String id) async => null;
  @override
  Future<CriProjet?> getCriProjetById(String id) async => null;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeRemote implements CriRemoteRepository {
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

Future<ProviderContainer> _pump(WidgetTester tester, Widget page) async {
  tester.view.physicalSize = const Size(1400, 6000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final container = ProviderContainer(overrides: [
    appDatabaseProvider.overrideWithValue(_FakeDb()),
    criRemoteRepositoryProvider.overrideWithValue(_FakeRemote()),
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

Map<String, FormBuilderFieldState> _fields(WidgetTester tester) =>
    tester.state<FormBuilderState>(find.byType(FormBuilder)).fields;

/// Saisit les heures dans les champs (leur `onChanged` met le CRI à jour),
/// comme le technicien. La date de fin passe par le contrôleur (switch
/// « plusieurs jours »).
Future<void> _setTimes(
  WidgetTester tester,
  void Function({DateTime? interventionDate, DateTime? endDate, bool clearEndDate}) update, {
  required DateTime start,
  required DateTime end,
  DateTime? endDate,
}) async {
  update(interventionDate: _day, endDate: endDate, clearEndDate: endDate == null);
  _fields(tester)['startTime']!.didChange(start);
  _fields(tester)['endTime']!.didChange(end);
  await tester.pump();
}

/// Valide le seul champ « Heure fin » (comme « Suivant » à l'étape Général)
/// et renvoie son message d'erreur.
String? _endTimeError(WidgetTester tester) {
  final field = _fields(tester)['endTime']!;
  field.validate();
  return field.errorText;
}

final _day = DateTime(2026, 11, 8);
final _night = DateTime(2026, 11, 8, 22);
final _twoAm = DateTime(2026, 11, 8, 2);

void main() {
  group('Service', () {
    testWidgets('nuit 22 h → 02 h : refusée sans date de fin, acceptée avec J+1', (tester) async {
      final container = await _pump(tester, const CriServiceFormPage());
      final notifier = container.read(criServiceFormProvider.notifier);

      await _setTimes(tester, notifier.updateGeneralInfo, start: _night, end: _twoAm);
      expect(container.read(criServiceFormProvider).currentCri!.interventionDurationMinutes, -1200);
      expect(_endTimeError(tester), endNotAfterStartMessage);

      await _setTimes(tester, notifier.updateGeneralInfo,
          start: _night, end: _twoAm, endDate: DateTime(2026, 11, 9));
      expect(container.read(criServiceFormProvider).currentCri!.interventionDurationMinutes, 240);
      expect(_endTimeError(tester), isNull);
    });

    testWidgets('journée 9 h → 17 h : acceptée', (tester) async {
      final container = await _pump(tester, const CriServiceFormPage());
      await _setTimes(tester, container.read(criServiceFormProvider.notifier).updateGeneralInfo,
          start: DateTime(2026, 11, 8, 9), end: DateTime(2026, 11, 8, 17));
      expect(container.read(criServiceFormProvider).currentCri!.interventionDurationMinutes, 480);
      expect(_endTimeError(tester), isNull);
    });
  });

  group('Projet', () {
    testWidgets('nuit 22 h → 02 h : refusée sans date de fin, acceptée avec J+1', (tester) async {
      final container = await _pump(tester, const CriProjetFormPage());
      final notifier = container.read(criProjetFormProvider.notifier);

      await _setTimes(tester, notifier.updateGeneralInfo, start: _night, end: _twoAm);
      expect(container.read(criProjetFormProvider).currentCri!.durationMinutes, -1200);
      expect(_endTimeError(tester), endNotAfterStartMessage);

      await _setTimes(tester, notifier.updateGeneralInfo,
          start: _night, end: _twoAm, endDate: DateTime(2026, 11, 9));
      expect(container.read(criProjetFormProvider).currentCri!.durationMinutes, 240);
      expect(_endTimeError(tester), isNull);
    });

    testWidgets('fin = début : refusée (durée nulle)', (tester) async {
      final container = await _pump(tester, const CriProjetFormPage());
      await _setTimes(tester, container.read(criProjetFormProvider.notifier).updateGeneralInfo,
          start: DateTime(2026, 11, 8, 10), end: DateTime(2026, 11, 8, 10));
      expect(_endTimeError(tester), endNotAfterStartMessage);
    });
  });
}
