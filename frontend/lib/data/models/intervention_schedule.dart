/// Règles d'horaires communes aux CRI Service et Projet.
library;

/// Durée d'un nouveau CRI : début = maintenant, fin = maintenant + 1 h.
const defaultInterventionLength = Duration(hours: 1);

/// Date de fin par défaut d'un nouveau CRI : `null` (fin le jour même), sauf
/// quand la fin par défaut tombe le lendemain (CRI ouvert après 23 h). Sans
/// cela, l'heure de fin serait lue sur la date de début (−1380 min au lieu
/// de 60) : le formulaire coche alors « plusieurs jours » d'office.
DateTime? defaultEndDate(DateTime start, DateTime end) {
  final sameDay =
      start.year == end.year && start.month == end.month && start.day == end.day;
  return sameDay ? null : end;
}

/// Message du champ « Heure fin » quand la durée calculée (même règle que
/// `CriServiceModel.calculateDuration`) est nulle ou négative.
const endNotAfterStartMessage =
    'Fin avant le début. Après minuit : « plusieurs jours » et date de fin';

/// Durée en minutes : jour de début + heure début → jour de fin (ou jour de
/// début) + heure fin, à la minute près.
int intervalMinutes(
  DateTime interventionDate,
  DateTime startTime,
  DateTime endTime, [
  DateTime? endDate,
]) {
  final start = DateTime(interventionDate.year, interventionDate.month,
      interventionDate.day, startTime.hour, startTime.minute);
  final day = endDate ?? interventionDate;
  final end = DateTime(day.year, day.month, day.day, endTime.hour, endTime.minute);
  return end.difference(start).inMinutes;
}

/// Erreur du champ « Heure fin » : la fin doit suivre le début. Une
/// intervention qui passe minuit se saisit avec « plusieurs jours ».
String? endNotAfterStartError({
  required DateTime interventionDate,
  required DateTime startTime,
  required DateTime endTime,
  DateTime? endDate,
}) {
  final minutes = intervalMinutes(interventionDate, startTime, endTime, endDate);
  return minutes <= 0 ? endNotAfterStartMessage : null;
}

/// Durée en jours, heures et minutes. Une durée négative (fin avant le début)
/// garde son signe au lieu d'être repliée sur 24 h (−1380 min ≠ « 1h00 »).
String formatInterventionDuration(int totalMinutes) {
  if (totalMinutes < 0) return '-${formatInterventionDuration(-totalMinutes)}';
  final days = totalMinutes ~/ (60 * 24);
  final hours = (totalMinutes % (60 * 24)) ~/ 60;
  final minutes = totalMinutes % 60;
  if (days > 0) {
    return '${days}j ${hours}h${minutes.toString().padLeft(2, '0')}';
  }
  if (hours > 0) {
    return '${hours}h${minutes.toString().padLeft(2, '0')}';
  }
  return '${minutes}min';
}
