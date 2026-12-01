-- ============================================================================
-- États des CRI (CRI papier) — ÉTAPE 1 : APERÇU, LECTURE SEULE — PostgreSQL
-- ============================================================================
-- Pourquoi : depuis le 27/04/2026 (commit 78cf408) le formulaire ne permettait
-- plus de choisir le résultat ; tout service partait en « nonResolu », même
-- terminé. L'API normalise à chaque enregistrement (CriStatuses.cs) ; l'étape 2
-- aligne les CRI déjà en base, avec la MÊME règle.
--
-- Règle (services hors brouillons) :
--   case « À suivre » cochée          → À suivre, ou son motif
--   case non cochée
--     partiellementResolu             → À suivre      (choix du technicien)
--     enAttentePieces                 → Pièce à remplacer          (idem)
--     escaladeNiveau2                 → Escalade constructeur      (idem)
--     nonResolu créé AVANT le 27/04   → À suivre      (résultat saisissable)
--     nonResolu créé DEPUIS le 27/04  → Terminée      (valeur par défaut)
--     le reste                        → Terminée
--   case absente (NULL)               → d'après le statut
-- La case est alignée sur le statut (« À suivre » = cochée) : les CRI marqués
-- « +1 récurrence » dans 1b s'ajoutent aux retours sur site du dashboard.
-- Projets : termine, sinon enCours. Brouillons : jamais touchés (normalisés à
-- leur enregistrement). Un projet n'a pas de résultat de service : ignoré.
--
-- À FAIRE RELIRE : la liste 1b. Le risque est un CRI « devient Terminée » dont
-- le technicien avait oublié la case « À suivre ».
-- Elle contient des données nominatives : ne pas la versionner ni la publier.
-- ============================================================================

BEGIN TRANSACTION READ ONLY;

-- ── 1a. Comptes ──
SELECT "InterventionType" AS type,
       "Status" = 'Draft' AS brouillon,
       "ResolutionStatus" AS statut_service,
       "AdditionalInterventionRequired" AS a_suivre,
       "ProjectStatus" AS statut_projet,
       "CreatedAt" < TIMESTAMPTZ '2026-04-27 00:00:00+00' AS avant_27_04,
       COUNT(*) AS nb
FROM "CRIForms"
GROUP BY 1, 2, 3, 4, 5, 6
ORDER BY 1, 2, 6 DESC, 3, 4, 5;

-- ── 1b. CRI qui changeraient, un par ligne ──
WITH calcul AS (
    SELECT c.*,
           CASE
               WHEN c."InterventionType" = 'Project' THEN
                   CASE WHEN c."ProjectStatus" = 'termine' THEN 'termine' ELSE 'enCours' END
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
           END AS nouveau,
           CASE WHEN c."InterventionType" = 'Project' THEN c."ProjectStatus" ELSE c."ResolutionStatus" END AS ancien
    FROM "CRIForms" c
    WHERE c."Status" <> 'Draft'
      AND (   (c."InterventionType" = 'Service' AND c."ResolutionStatus" IS NOT NULL)
           OR (c."InterventionType" = 'Project' AND c."ProjectStatus" IS NOT NULL))
)
SELECT k."Id" AS id,
       k."InterventionDate"::date AS date_intervention,
       k."CreatedAt"::date AS cree_le,
       k."InterventionType" AS type,
       COALESCE(k."TicketNumber", k."ProjectNumber") AS reference,
       k."ClientName" AS client,
       k."ClientSite" AS site,
       TRIM(COALESCE(u."FirstName", '') || ' ' || COALESCE(u."LastName", '')) AS technicien,
       k.ancien AS ancien_statut,
       k.nouveau AS nouveau_statut,
       COALESCE(k."AdditionalInterventionRequired"::text, 'absente') AS case_a_suivre,
       k."InterventionType" = 'Service' AND k.nouveau <> 'resolu'
           AND k."AdditionalInterventionRequired" IS NOT TRUE AS plus_1_recurrence,
       CASE
           WHEN k.nouveau = 'resolu' THEN 'DEVIENT TERMINÉE : case oubliée ?'
           WHEN k.ancien = 'resolu' THEN 'résolu mais case « À suivre » cochée'
           WHEN k.ancien = 'nonResolu' AND NOT COALESCE(k."AdditionalInterventionRequired", true)
               THEN 'avant le 27/04, « non résolu » sans la case'
           ELSE 'simple renommage'
       END AS a_verifier
FROM calcul k
LEFT JOIN "Users" u ON u."Id" = k."TechnicianId"
WHERE k.ancien IS DISTINCT FROM k.nouveau
ORDER BY (k.nouveau = 'resolu') DESC, k."InterventionDate", k."Id";

ROLLBACK;
