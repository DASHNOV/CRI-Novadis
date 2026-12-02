import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_form_builder/flutter_form_builder.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novadis_cri/core/network/dio_provider.dart';
import 'package:novadis_cri/core/storage/storage_service.dart';
import 'package:novadis_cri/data/local/app_database.dart';
import 'package:novadis_cri/data/models/cri_projet_model.dart';
import 'package:novadis_cri/data/models/cri_service_model.dart';
import 'package:novadis_cri/data/models/site_model.dart';
import 'package:novadis_cri/data/repositories/cri_remote_repository.dart';
import 'package:novadis_cri/features/cri_form/controllers/cri_projet_controller.dart';
import 'package:novadis_cri/features/cri_form/controllers/cri_service_controller.dart';
import 'package:novadis_cri/features/cri_form/pages/cri_projet_form_page.dart';
import 'package:novadis_cri/features/cri_form/pages/cri_service_form_page.dart';

/// Les fournisseurs d'état des formulaires vivent plus longtemps que les
/// pages : ouvrir un CRI, quitter, puis ouvrir un nouveau CRI (ou un autre
/// CRI) ne doit jamais afficher les valeurs du précédent. Incident du
/// 02/12/2026 (« Nom du client » du CRI précédent sur un nouveau CRI).

class _FakeDb implements AppDatabase {
  @override
  Future<CriService?> getCriServiceById(String id) async => null;
  @override
  Future<CriProjet?> getCriProjetById(String id) async => null;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Serveur factice : ne connaît que les CRI de [cris] (par id).
class _FakeRemote implements CriRemoteRepository {
  _FakeRemote(this.cris);
  final Map<String, dynamic> cris;

  @override
  Future<dynamic> fetchCriById(String id) async => cris[id];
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

ProviderContainer _container(WidgetTester tester, Map<String, dynamic> cris) {
  tester.view.physicalSize = const Size(1400, 6000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final container = ProviderContainer(overrides: [
    appDatabaseProvider.overrideWithValue(_FakeDb()),
    criRemoteRepositoryProvider.overrideWithValue(_FakeRemote(cris)),
    dioProvider.overrideWithValue(Dio()),
    storageServiceProvider.overrideWithValue(_FakeStorage()),
  ]);
  addTearDown(container.dispose);
  return container;
}

/// Monte [page] sur le même conteneur, comme une nouvelle navigation : la
/// page précédente est démontée, l'état des fournisseurs est conservé.
Future<void> _open(WidgetTester tester, ProviderContainer container, Widget page) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pumpWidget(UncontrolledProviderScope(
    container: container,
    child: MaterialApp(home: page),
  ));
  await tester.pumpAndSettle();
}

String _fieldText(WidgetTester tester, String hint) => tester
    .widget<TextField>(find.byWidgetPredicate(
      (w) => w is TextField && w.decoration?.hintText == hint,
      skipOffstage: false,
    ))
    .controller!
    .text;

/// Valeur que la validation FormBuilder verrait à la soumission.
dynamic _formValue(WidgetTester tester, String name) => tester
    .state<FormBuilderState>(find.byType(FormBuilder, skipOffstage: false))
    .fields[name]
    ?.value;

void main() {
  final service = CriServiceModel.empty(id: 'a', technicianName: 'Tech').copyWith(
    clientName: 'Client A',
    address: '1 rue A',
    ville: 'Lyon',
    clientContact: 'M. A',
  );
  final projet = CriProjetModel.empty(id: 'p', technicianName: 'Tech').copyWith(
    clientName: 'Client P',
    address: '1 rue P',
    ville: 'Lille',
    clientContact: 'M. P',
  );

  group('service', () {
    testWidgets('CRI existant : client et adresse relus', (tester) async {
      final container = _container(tester, {'a': service});
      await _open(tester, container, const CriServiceFormPage(criId: 'a'));

      expect(_fieldText(tester, 'Nom du client'), 'Client A');
      expect(_fieldText(tester, 'Adresse'), '1 rue A');
      expect(_fieldText(tester, 'Ville'), 'Lyon');
      expect(_formValue(tester, 'clientName'), 'Client A');
    });

    testWidgets('nouveau CRI après un autre : aucun champ du précédent', (tester) async {
      final container = _container(tester, {'a': service});
      await _open(tester, container, const CriServiceFormPage(criId: 'a'));
      await _open(tester, container, const CriServiceFormPage());

      final cri = container.read(criServiceFormProvider).currentCri!;
      expect(cri.id, isNot('a'));
      expect(cri.clientName, isEmpty);
      for (final hint in ['Nom du client', 'Adresse', 'Ville', 'Contact client']) {
        expect(_fieldText(tester, hint), isEmpty, reason: hint);
      }
      // Sinon la validation passe sur un nom affiché mais absent du CRI.
      expect(_formValue(tester, 'clientName'), isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets('CRI introuvable après un autre : pas de formulaire du précédent', (tester) async {
      final container = _container(tester, {'a': service});
      await _open(tester, container, const CriServiceFormPage(criId: 'a'));
      await _open(tester, container, const CriServiceFormPage(criId: 'absent'));

      expect(container.read(criServiceFormProvider).currentCri, isNull);
      expect(find.byType(FormBuilder, skipOffstage: false), findsNothing);
      expect(find.text('CRI introuvable'), findsOneWidget);
    });
  });

  group('projet', () {
    testWidgets('CRI existant : client et adresse relus', (tester) async {
      final container = _container(tester, {'p': projet});
      await _open(tester, container, const CriProjetFormPage(criId: 'p'));

      expect(_fieldText(tester, 'Nom du client'), 'Client P');
      expect(_fieldText(tester, 'Adresse'), '1 rue P');
      expect(_fieldText(tester, 'Ville'), 'Lille');
      expect(_formValue(tester, 'clientName'), 'Client P');
    });

    testWidgets('nouveau CRI après un autre : aucun champ du précédent', (tester) async {
      final container = _container(tester, {'p': projet});
      await _open(tester, container, const CriProjetFormPage(criId: 'p'));
      await _open(tester, container, const CriProjetFormPage());

      final cri = container.read(criProjetFormProvider).currentCri!;
      expect(cri.id, isNot('p'));
      expect(cri.clientName, isEmpty);
      for (final hint in ['Nom du client', 'Adresse', 'Ville', 'Contact client']) {
        expect(_fieldText(tester, hint), isEmpty, reason: hint);
      }
      expect(_formValue(tester, 'clientName'), isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets('CRI introuvable après un autre : pas de formulaire du précédent', (tester) async {
      final container = _container(tester, {'p': projet});
      await _open(tester, container, const CriProjetFormPage(criId: 'p'));
      await _open(tester, container, const CriProjetFormPage(criId: 'absent'));

      expect(container.read(criProjetFormProvider).currentCri, isNull);
      expect(find.byType(FormBuilder, skipOffstage: false), findsNothing);
      expect(find.text('CRI introuvable'), findsOneWidget);
    });
  });
}
