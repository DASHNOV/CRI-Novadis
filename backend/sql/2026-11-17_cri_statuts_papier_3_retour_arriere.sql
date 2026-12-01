-- ============================================================================
-- États des CRI (CRI papier) — ÉTAPE 3 : RETOUR ARRIÈRE de l'étape 2 — PostgreSQL
-- ============================================================================
-- Remet les valeurs d'avant l'étape 2 depuis "CRIStatutsSauvegarde".
-- Un CRI réenregistré depuis (valeur différente de celle posée par l'étape 2)
-- n'est PAS écrasé : il est listé à la fin.
--
-- Lancer avec : psql -v ON_ERROR_STOP=1 -f <ce fichier>
-- La table de sauvegarde est conservée ; la supprimer à la main une fois le
-- résultat validé : DROP TABLE "CRIStatutsSauvegarde";
-- ============================================================================

BEGIN;

UPDATE "CRIForms" c
SET "ResolutionStatus" = s.ancien_resultat,
    "AdditionalInterventionRequired" = s.ancienne_case,
    "ProjectStatus" = s.ancien_projet
FROM "CRIStatutsSauvegarde" s
WHERE c."Id" = s."Id"
  AND c."ResolutionStatus" IS NOT DISTINCT FROM s.nouveau_resultat
  AND c."AdditionalInterventionRequired" IS NOT DISTINCT FROM s.nouvelle_case
  AND c."ProjectStatus" IS NOT DISTINCT FROM s.nouveau_projet
  AND (c."UpdatedAt" IS NULL OR c."UpdatedAt" <= s.modifie_le);

-- CRI modifiés depuis l'étape 2, laissés tels quels.
SELECT c."Id", c."InterventionDate"::date, c."ResolutionStatus", c."ProjectStatus", c."UpdatedAt"
FROM "CRIForms" c
JOIN "CRIStatutsSauvegarde" s ON s."Id" = c."Id"
WHERE c."ResolutionStatus" IS DISTINCT FROM s.ancien_resultat
   OR c."AdditionalInterventionRequired" IS DISTINCT FROM s.ancienne_case
   OR c."ProjectStatus" IS DISTINCT FROM s.ancien_projet;

COMMIT;
