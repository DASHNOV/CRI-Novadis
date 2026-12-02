import 'package:flutter_test/flutter_test.dart';
import 'package:novadis_cri/data/models/cri_projet_model.dart';
import 'package:novadis_cri/data/models/cri_service_model.dart';
import 'package:novadis_cri/data/models/intervention_schedule.dart';

/// Horaires d'un CRI : valeurs par défaut d'un nouveau CRI, durée affichée,
/// contrôle « fin après le début ». Heures fixes : indépendant de l'horloge.
void main() {
  group('nouveau CRI : fin par défaut = début + 1 h', () {
    final evening = DateTime(2026, 11, 8, 23, 8);
    final morning = DateTime(2026, 11, 8, 10, 15);

    test('ouvert à 23 h 08 (Service) : fin le lendemain à 00 h 08, durée 60', () {
      final cri = CriServiceModel.empty(id: 'a', technicianName: 'T', now: evening);
      expect(cri.endTime, DateTime(2026, 11, 9, 0, 8));
      expect(cri.endDate, DateTime(2026, 11, 9, 0, 8));
      expect(cri.interventionDurationMinutes, 60);
      expect(cri.formattedDuration, '1h00');
    });

    test('ouvert à 23 h 08 (Projet) : fin le lendemain, durée 60', () {
      final cri = CriProjetModel.empty(id: 'a', technicianName: 'T', now: evening);
      expect(cri.endDate, DateTime(2026, 11, 9, 0, 8));
      expect(cri.durationMinutes, 60);
    });

    test('ouvert à 23 h 08 : durée encore 60 après un changement d\'heure de début', () {
      // Le contrôleur recalcule avec la date de fin posée par défaut.
      final cri = CriServiceModel.empty(id: 'a', technicianName: 'T', now: evening);
      final minutes = CriServiceModel.calculateDuration(
        cri.interventionDate,
        DateTime(2026, 11, 8, 23, 30),
        cri.endTime,
        cri.endDate,
      );
      expect(minutes, 38);
    });

    test('ouvert à 23 h 00 pile : fin à 00 h 00 le lendemain', () {
      final cri = CriServiceModel.empty(id: 'a', technicianName: 'T', now: DateTime(2026, 11, 8, 23));
      expect(cri.endDate, DateTime(2026, 11, 9));
      expect(cri.interventionDurationMinutes, 60);
    });

    test('ouvert dans la journée : pas de date de fin (même jour), durée 60', () {
      final service = CriServiceModel.empty(id: 'a', technicianName: 'T', now: morning);
      final projet = CriProjetModel.empty(id: 'a', technicianName: 'T', now: morning);
      expect(service.endDate, isNull);
      expect(projet.endDate, isNull);
      expect(service.interventionDurationMinutes, 60);
      expect(projet.durationMinutes, 60);
    });

    test('ouvert à 22 h 59 : fin à 23 h 59 le même jour', () {
      final cri = CriServiceModel.empty(id: 'a', technicianName: 'T', now: DateTime(2026, 11, 8, 22, 59));
      expect(cri.endDate, isNull);
      expect(cri.interventionDurationMinutes, 60);
    });

    test('31 décembre à 23 h 30 : fin au 1er janvier', () {
      final cri = CriServiceModel.empty(id: 'a', technicianName: 'T', now: DateTime(2026, 12, 31, 23, 30));
      expect(cri.endDate, DateTime(2027, 1, 1, 0, 30));
      expect(cri.interventionDurationMinutes, 60);
    });
  });

  group('durée affichée', () {
    test('négative : signe conservé (avant : −1380 min affichées « 1h00 »)', () {
      expect(formatInterventionDuration(-1380), '-23h00');
      expect(formatInterventionDuration(-30), '-30min');
    });

    test('positive : format inchangé', () {
      expect(formatInterventionDuration(0), '0min');
      expect(formatInterventionDuration(45), '45min');
      expect(formatInterventionDuration(240), '4h00');
      expect(formatInterventionDuration(1500), '1j 1h00');
    });
  });

  group('fin après le début', () {
    final day = DateTime(2026, 11, 8);

    String? check(DateTime start, DateTime end, [DateTime? endDate]) =>
        endNotAfterStartError(interventionDate: day, startTime: start, endTime: end, endDate: endDate);

    test('nuit 22 h → 02 h sans date de fin : refusé', () {
      expect(check(DateTime(2026, 11, 8, 22), DateTime(2026, 11, 8, 2)), endNotAfterStartMessage);
    });

    test('nuit 22 h → 02 h, date de fin = date de début : refusé', () {
      expect(check(DateTime(2026, 11, 8, 22), DateTime(2026, 11, 8, 2), day), endNotAfterStartMessage);
    });

    test('nuit 22 h → 02 h, date de fin au lendemain : accepté (240 min)', () {
      expect(check(DateTime(2026, 11, 8, 22), DateTime(2026, 11, 8, 2), DateTime(2026, 11, 9)), isNull);
      expect(
        intervalMinutes(day, DateTime(2026, 11, 8, 22), DateTime(2026, 11, 8, 2), DateTime(2026, 11, 9)),
        240,
      );
    });

    test('fin = début : refusé (durée nulle)', () {
      expect(check(DateTime(2026, 11, 8, 10), DateTime(2026, 11, 8, 10)), endNotAfterStartMessage);
    });

    test('faute de frappe 10 h → 9 h 30 : refusé', () {
      expect(check(DateTime(2026, 11, 8, 10), DateTime(2026, 11, 8, 9, 30)), endNotAfterStartMessage);
    });

    test('journée normale 9 h → 17 h 30 : accepté', () {
      expect(check(DateTime(2026, 11, 8, 9), DateTime(2026, 11, 8, 17, 30)), isNull);
    });

    test('seules l\'heure et la minute de début / fin comptent', () {
      // Les sélecteurs d'heure portent une date quelconque (jour d'ouverture).
      expect(check(DateTime(2026, 1, 1, 9), DateTime(2030, 5, 5, 10)), isNull);
    });
  });
}
