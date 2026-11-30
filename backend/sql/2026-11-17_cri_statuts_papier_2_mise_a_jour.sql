-- ============================================================================
-- États des CRI (CRI papier) — ÉTAPE 2 : MISE À JOUR — PostgreSQL
-- ============================================================================
-- Seulement APRÈS : sauvegarde de la base, API déployée (CriStatuses.cs), étape 1
-- relue par le métier. Règle : voir l'étape 1.
--
-- Lancer avec : psql -v ON_ERROR_STOP=1 -f <ce fichier>
-- Rejouable : un second passage ne change rien (et garde la première sauvegarde).
-- Le JSON « Data » n'est pas modifié : l'app le relit avec la même règle.
-- Retour arrière : étape 3, depuis la table "CRIStatutsSauvegarde" créée ici.
-- ============================================================================

BEGIN;

-- ── Décisions de la relecture ──
-- Une ligne par CRI dont le nouveau statut proposé est FAUX. Décision : resolu,
-- aSuivre, pieceARemplacer, escaladeConstructeur, interventionAPlanifier, attenteClient.
-- Limite : le JSON n'étant pas modifié, faire rouvrir et réenregistrer ces CRI
-- dans l'app par leur auteur pour que la décision tienne.
CREATE TEMP TABLE relecture (id uuid PRIMARY KEY, decision varchar(30) NOT NULL CHECK (decision IN
    ('resolu', 'aSuivre', 'pieceARemplacer', 'escaladeConstructeur', 'interventionAPlanifier', 'attenteClient')))
    ON COMMIT DROP;
-- INSERT INTO relecture (id, decision) VALUES
--     ('00000000-0000-0000-0000-000000000000', 'aSuivre');

-- ── Calcul (même règle que l'étape 1, décisions en plus) ──
CREATE TEMP TABLE changements ON COMMIT DROP AS
SELECT x."Id", x.ancien_resultat, x.ancienne_case, x.ancien_projet,
       x.nouveau_resultat,
       -- La case suit le statut : sans cela, un second passage relirait
       -- « aSuivre sans la case » comme Terminée.
       CASE WHEN x.type <> 'Service' THEN x.ancienne_case
            WHEN x.nouveau_resultat <> 'resolu' THEN true
            WHEN x.decision IS NOT NULL THEN false
            ELSE x.ancienne_case END AS nouvelle_case,
       x.nouveau_projet
FROM (
    SELECT c."Id", c."InterventionType" AS type, r.decision,
           c."ResolutionStatus" AS ancien_resultat,
           c."AdditionalInterventionRequired" AS ancienne_case,
           c."ProjectStatus" AS ancien_projet,
           CASE WHEN c."InterventionType" = 'Service' THEN
               COALESCE(r.decision, CASE
                   WHEN NOT (
                            COALESCE(c."AdditionalInterventionRequired",
                                     c."ResolutionStatus" NOT IN ('resolu', 'Résolu'))
                            OR c."ResolutionStatus" IN ('partiellementResolu', 'enAttentePieces', 'escaladeNiveau2')
                            OR (c."ResolutionStatus" = 'nonResolu'
                                AND c."CreatedAt" < TIMESTAMPTZ '2026-04-27 00:00:00+00')
                        ) THEN 'resolu'
                   WHEN c."ResolutionStatus" = 'enAttentePieces' THEN 'pieceARemplacer'
                   WHEN c."ResolutionStatus" = 'escaladeNiveau2' THEN 'escaladeConstructeur'
                   WHEN c."ResolutionStatus" IN ('pieceARemplacer', 'escaladeConstructeur',
                                                 'interventionAPlanifier', 'attenteClient') THEN c."ResolutionStatus"
                   ELSE 'aSuivre'
               END)
           ELSE c."ResolutionStatus" END AS nouveau_resultat,
           CASE WHEN c."InterventionType" = 'Project' THEN
               CASE WHEN c."ProjectStatus" = 'termine' THEN 'termine' ELSE 'enCours' END
           ELSE c."ProjectStatus" END AS nouveau_projet
    FROM "CRIForms" c
    LEFT JOIN relecture r ON r.id = c."Id"
    WHERE c."Status" <> 'Draft'
      AND (   (c."InterventionType" = 'Service' AND c."ResolutionStatus" IS NOT NULL)
           OR (c."InterventionType" = 'Project' AND c."ProjectStatus" IS NOT NULL))
) x;

-- Une décision qui ne vise aucun service concerné est une erreur de saisie.
DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM relecture r WHERE NOT EXISTS (
        SELECT 1 FROM "CRIForms" c WHERE c."Id" = r.id
            AND c."InterventionType" = 'Service' AND c."Status" <> 'Draft' AND c."ResolutionStatus" IS NOT NULL)) THEN
        RAISE EXCEPTION 'relecture : un identifiant ne correspond à aucun service rendu';
    END IF;
END $$;

DELETE FROM changements
WHERE ancien_resultat IS NOT DISTINCT FROM nouveau_resultat
  AND ancienne_case IS NOT DISTINCT FROM nouvelle_case
  AND ancien_projet IS NOT DISTINCT FROM nouveau_projet;

-- ── Sauvegarde des seules valeurs modifiées ──
CREATE TABLE IF NOT EXISTS "CRIStatutsSauvegarde" (
    "Id" uuid PRIMARY KEY,
    ancien_resultat varchar(30), ancienne_case boolean, ancien_projet varchar(30),
    nouveau_resultat varchar(30), nouvelle_case boolean, nouveau_projet varchar(30),
    modifie_le timestamptz NOT NULL DEFAULT now()
);
INSERT INTO "CRIStatutsSauvegarde"
    ("Id", ancien_resultat, ancienne_case, ancien_projet, nouveau_resultat, nouvelle_case, nouveau_projet)
SELECT "Id", ancien_resultat, ancienne_case, ancien_projet, nouveau_resultat, nouvelle_case, nouveau_projet
FROM changements
-- CRI déjà modifié par un passage précédent : garder l'original, suivre la nouvelle valeur.
ON CONFLICT ("Id") DO UPDATE SET
    nouveau_resultat = EXCLUDED.nouveau_resultat,
    nouvelle_case = EXCLUDED.nouvelle_case,
    nouveau_projet = EXCLUDED.nouveau_projet,
    modifie_le = now();

UPDATE "CRIForms" c
SET "ResolutionStatus" = k.nouveau_resultat,
    "AdditionalInterventionRequired" = k.nouvelle_case,
    "ProjectStatus" = k.nouveau_projet
FROM changements k
WHERE c."Id" = k."Id";

-- ── Contrôle : arrêt (et annulation) si une ancienne valeur subsiste ──
DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM "CRIForms" WHERE "Status" <> 'Draft' AND "InterventionType" = 'Service'
               AND "ResolutionStatus" NOT IN ('resolu', 'aSuivre', 'pieceARemplacer', 'escaladeConstructeur',
                                              'interventionAPlanifier', 'attenteClient'))
       OR EXISTS (SELECT 1 FROM "CRIForms" WHERE "Status" <> 'Draft' AND "InterventionType" = 'Project'
                  AND "ProjectStatus" NOT IN ('enCours', 'termine')) THEN
        RAISE EXCEPTION 'contrôle : une valeur hors CRI papier subsiste, rien n''est modifié';
    END IF;
END $$;

SELECT "InterventionType", "ResolutionStatus", "ProjectStatus", COUNT(*)
FROM "CRIForms" WHERE "Status" <> 'Draft' GROUP BY 1, 2, 3 ORDER BY 1, 2, 3;

COMMIT;
