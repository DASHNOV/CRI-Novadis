-- ============================================================================
-- Durées des CRI — CONTRÔLE, LECTURE SEULE — PostgreSQL
-- ============================================================================
-- Pourquoi : la Vue Globale affiche une durée moyenne de 12 h 16. Les stats
-- (GlobalStatsService, PersonalStatsController, SiteSummaryService) ne gardent
-- que "DureeMinutes" > 0, brouillons exclus : les durées négatives n'entrent
-- pas dans la moyenne, mais une intervention sur plusieurs jours compte les
-- nuits (Service 9 h J → 17 h J+2 = 3360 min = 56 h) et peut la tirer vers le
-- haut.
--
-- Ce script ne modifie rien (transaction READ ONLY, terminée par ROLLBACK ;
-- aucun CREATE, même temporaire, n'y est permis). Non exécuté à l'écriture :
-- aucun accès à la base de production.
-- Il ne lit ni nom de client ni nom de technicien : seulement des Id.
--
-- Origine de "DureeMinutes" (CRIController.ExtractDataFields) :
--   Service : "interventionDurationMinutes" du JSON Data (calculé par l'app,
--             date de fin comprise).
--   Projet  : recalculé par l'API. Avant le correctif « fin après minuit »,
--             heure fin − heure début, SANS la date de fin ("endDate") : un
--             projet de nuit 22 h → 02 h (J+1) vaut −1200, un projet sur
--             plusieurs jours perd ses jours. Après le correctif, la date de
--             fin compte (240, et 3360 pour 9 h J → 17 h J+2).
--   La colonne "duree_projet_corrigee" (requête 3) applique la nouvelle règle :
--   elle montre ce que deviendra un Projet à son prochain enregistrement
--   (rien n'est recalculé en base sans réenregistrement).
--
-- Périmètre : toute la base, comme le filtre « Tout » de la Vue Globale. Pour
-- une période, ajouter AND "InterventionDate" >= … à chaque requête.
-- ============================================================================

BEGIN TRANSACTION READ ONLY;

-- ── 1. Répartition des durées (brouillons exclus, comme les stats) ──
SELECT "InterventionType" AS type,
       CASE
           WHEN "DureeMinutes" IS NULL  THEN '0. vide'
           WHEN "DureeMinutes" <= 0     THEN '1. <= 0 (ignorée par les moyennes)'
           WHEN "DureeMinutes" <= 1440  THEN '2. 1 min à 24 h'
           ELSE                              '3. > 24 h (plusieurs jours)'
       END AS tranche,
       COUNT(*)                             AS nb,
       SUM("DureeMinutes")                  AS minutes_total,
       ROUND(AVG("DureeMinutes") / 60.0, 2) AS heures_moyennes
FROM "CRIForms"
WHERE "Status" <> 'Draft'
GROUP BY 1, 2
ORDER BY 1, 2;

-- ── 2. Effet des > 24 h sur la moyenne affichée ──
-- moyenne_affichee_h = règle actuelle des stats (> 0, brouillons exclus).
SELECT COUNT(*) FILTER (WHERE "DureeMinutes" > 0)                              AS nb_comptes,
       ROUND(AVG("DureeMinutes") FILTER (WHERE "DureeMinutes" > 0) / 60.0, 2)  AS moyenne_affichee_h,
       ROUND(AVG("DureeMinutes") FILTER (WHERE "DureeMinutes" BETWEEN 1 AND 1440) / 60.0, 2)
                                                                              AS moyenne_sans_plus_de_24h_h,
       ROUND((percentile_cont(0.5) WITHIN GROUP (ORDER BY "DureeMinutes")
              FILTER (WHERE "DureeMinutes" > 0) / 60.0)::numeric, 2)         AS mediane_h,
       COUNT(*) FILTER (WHERE "DureeMinutes" > 1440)                           AS nb_plus_de_24h,
       COUNT(*) FILTER (WHERE "DureeMinutes" <= 0)                             AS nb_negatives_ou_nulles
FROM "CRIForms"
WHERE "Status" <> 'Draft';

-- ── 3. Liste détaillée (brouillons inclus, signalés par "Status") ──
-- Lignes retenues : durée <= 0, durée > 24 h, ou Projet dont la durée
-- changera au prochain enregistrement (règle « date de fin comprise »).
-- JSON Data lu seulement s'il ressemble à un objet : un texte invalide ferait
-- échouer tout le script.
WITH base AS (
    SELECT c."Id",
           c."InterventionType",
           c."Status",
           c."InterventionDate",
           c."HeureDebut",
           c."HeureFin",
           c."DureeMinutes",
           c."Duration",
           CASE WHEN ltrim(c."Data") LIKE '{%' THEN c."Data"::jsonb END AS d
    FROM "CRIForms" c
),
calc AS (
    SELECT b.*,
           b.d ->> 'endDate'                     AS end_date_json,
           b.d ->> 'interventionDurationMinutes' AS duree_json_service,
           CASE
               WHEN b."InterventionType" = 'Project'
                    AND b."HeureDebut" IS NOT NULL AND b."HeureFin" IS NOT NULL
                    AND b.d ->> 'interventionDate' IS NOT NULL
               THEN (EXTRACT(EPOCH FROM
                       (COALESCE(left(b.d ->> 'endDate', 10), left(b.d ->> 'interventionDate', 10))::date
                            + date_trunc('minute', b."HeureFin"))
                     - (left(b.d ->> 'interventionDate', 10)::date
                            + date_trunc('minute', b."HeureDebut"))) / 60)::int
           END AS duree_projet_corrigee
    FROM base b
)
SELECT "Id",
       "InterventionType" AS type,
       "Status",
       "InterventionDate",
       "HeureDebut",
       "HeureFin",
       end_date_json,
       "DureeMinutes",
       ROUND("DureeMinutes" / 60.0, 2) AS duree_h,
       "Duration"          AS duration_heures_colonne,
       duree_json_service,
       duree_projet_corrigee,
       CASE
           WHEN "InterventionType" = 'Project'
                AND duree_projet_corrigee IS DISTINCT FROM "DureeMinutes"
               THEN 'projet : date de fin ignorée par l''API, '
                    || COALESCE(duree_projet_corrigee::text, '?') || ' min au prochain enregistrement'
           WHEN "DureeMinutes" <= 0 AND end_date_json IS NULL
               THEN 'fin avant début, sans date de fin (nuit ou ouvert après 23 h ?)'
           WHEN "DureeMinutes" <= 0
               THEN 'fin avant début malgré une date de fin (saisie à vérifier)'
           WHEN end_date_json IS NOT NULL
               THEN 'plusieurs jours : nuits comptées'
           ELSE 'plus de 24 h sans date de fin (saisie à vérifier)'
       END AS diagnostic
FROM calc
WHERE "DureeMinutes" <= 0
   OR "DureeMinutes" > 1440
   OR ("InterventionType" = 'Project' AND duree_projet_corrigee IS DISTINCT FROM "DureeMinutes")
ORDER BY "DureeMinutes" DESC NULLS LAST;

ROLLBACK;
