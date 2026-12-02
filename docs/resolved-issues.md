# Incidents résolus — Novadis CRI 2.0

> Journal des bugs complexes et erreurs de logique résolus.
> **À consulter avant toute nouvelle correction** (cf. `CLAUDE.md`).
> Style télégraphique, entrée la plus récente en haut.

## Format d'une entrée

```
## [AAAA-MM-JJ] Titre court du problème
- **Symptôme** : ce qui était observé (erreur, comportement).
- **Cause** : la vraie cause racine identifiée.
- **Correctif** : ce qui a été changé (fichiers / logique).
- **Prévention** : règle à suivre pour éviter la régression.
```

---

<!-- Ajouter les incidents résolus ci-dessous, du plus récent au plus ancien. -->

## [2026-12-02] « Valider manuellement » (En attente → Signé) qui ne tient pas : le CRI repasse « En attente »
- **Symptôme** : remonté par un technicien ; la bascule manuelle d'un CRI « En attente » vers « Signé » ne fonctionne pas, le CRI revient « En attente ».
- **Cause** : `PATCH /cri/{id}/signature` écrit `MANUAL_VALIDATION` dans la **colonne** `ClientSignature` seulement ; le JSON `data` de l'app garde `clientSignature: null`. Tout réenregistrement complet (`POST /CRI` même id ou `PUT`) recopiait `src.ClientSignature` (`ApplyTo`) → validation effacée. Déclencheurs : formulaire rouvert (le contrôleur charge le CRI depuis `data`), CRI resté « pending » sur l'appareil (photo en échec…) rejoué par `SyncService` à chaque ouverture de liste / toutes les 2 min.
- **Correctif** : `CRIController.MergeClientSignature` — une signature vide envoyée ne remplace pas `MANUAL_VALIDATION` ; une vraie signature la remplace ; seul le PATCH la retire. Tests : `CRIControllerTests.ManualValidation_*`.
- **Prévention** : une valeur posée par un endpoint dédié (PATCH) hors du JSON `data` doit être protégée dans `ApplyTo`, sinon le prochain enregistrement complet l'écrase.

## [2026-12-02] Vue Globale : durée moyenne 12 h 16 ; CRI de nuit à durée négative (correctif `0b6db71` reporté sur main)
- **Symptôme** :
  - Vue Globale : durée moyenne 12 h 16 (base de production non consultée).
  - Sur main (production) : nouveau CRI ouvert entre 23 h et minuit → fin par défaut 00 h **du même jour** → −1380 min envoyées ; saisie de nuit 22 h → 02 h sans « plusieurs jours » → −1200 min, aucune erreur ; écran « 1h00 » / « 4h00 » (`%` Dart replie le négatif sur 24 h). API, CRI Projet : `DureeMinutes` = `HeureFin − HeureDebut`, `endDate` ignorée.
  - Correctif écrit le 2026-11-09 dans la refonte (`0b6db71`, branche locale `fix/cri-fin-minuit`), jamais livré sur main.
- **Cause de la moyenne (analyse du code)** :
  - Moyenne = `AVG(DureeMinutes)` des CRI non brouillons avec `DureeMinutes > 0`, Service + Projet (`GlobalStatsService`, idem `PersonalStatsController`, `SiteSummaryService`) → les durées négatives sont **ignorées**, elles n'élèvent pas la moyenne.
  - `DureeMinutes` = temps écoulé début → fin : un service sur plusieurs jours compte ses nuits (9 h J → 17 h J+2 = 3360 min = 56 h). Quelques CRI suffisent (1 CRI de 56 h + 9 de 2 h → moyenne 7 h 24).
  - Projet sur main : `endDate` ignorée → un projet sur plusieurs jours vaut ses seules heures (9 h → 17 h J+2 = 480 au lieu de 3360). Avec le correctif, ces projets **augmentent** la moyenne, à leur prochain enregistrement (pas de recalcul en base).
- **Correctif** (report manuel de `0b6db71` depuis origin/main, branche `fix/cri-fin-minuit-main`) :
  - Repris tel quel : `lib/data/models/intervention_schedule.dart` (`defaultEndDate`, `intervalMinutes`, `endNotAfterStartError`, `formatInterventionDuration`), `Cri*Model.empty(now:)` + `endDate` par défaut, validateur « Heure fin » des deux formulaires (bloque « Suivant » et l'envoi), `CRIController.ComputeDurationMinutes` (Projet, date de fin comprise), tests `intervention_schedule_test.dart` et `CRIControllerTests.CreateCRI_Projet_DurationUsesEndDate`.
  - Adapté à main : `CriServiceModel.empty` garde « Terminée » par défaut (CRI papier, 2026-11-30) ; validateur posé dans la mise en page des formulaires de main.
  - Non repris (propre à la refonte) : `form_payload_parity_test.dart` et ses goldens, entrées de docs du lot 4. Remplacé par `test/widgets/cri_horaires_form_test.dart` (22 h → 02 h refusé puis accepté avec J+1, 9 h → 17 h accepté, fin = début refusé ; Service et Projet).
  - Contrôle : `backend/sql/2026-12-02_cri_durees_controle.sql` (lecture seule, `BEGIN READ ONLY` … `ROLLBACK`, sans nom de client ni de technicien) : répartition des durées, moyenne affichée / sans > 24 h / médiane, liste des durées ≤ 0 et > 24 h, projets dont la durée changera. Vérifié sur un Postgres 16 jetable avec données fictives ; **non exécuté sur la production**.
- **Question métier ouverte (non tranchée)** : la « durée » d'un CRI est-elle le **temps écoulé** (début → fin, nuits comprises : règle actuelle de l'app, de l'API et du correctif) ou les **heures travaillées** ?
  - Temps écoulé : moyenne = durée d'immobilisation ; une intervention sur plusieurs jours la tire vers le haut ; aucune saisie en plus.
  - Heures travaillées : non déductible de début / fin dès qu'il y a plusieurs jours → saisie à ajouter (total déclaré ou heures par jour) ; touche formulaires, PDF, export Excel (totaux), stats, fiche site.
  - Pistes d'affichage sans changer la donnée : médiane, moyenne hors > 24 h, durée « par jour ». À arbitrer après lecture du résultat de la requête de contrôle.
- **Risques résiduels** : CRI déjà en base à durée négative ou Projet sans date de fin non corrigés (réenregistrement nécessaire ; un CRI soumis à durée négative ne peut plus être réenregistré sans corriger ses heures, voulu). Totaux de l'export Excel : négatifs encore additionnés (`XlsxExportService`, `Sum(DureeMinutes ?? 0)`).
- **Prévention** : toute durée de CRI passe par `intervalMinutes` (front) / `ComputeDurationMinutes` (API) ; jamais d'heure de fin sans sa date. Valeur par défaut dérivée de l'horloge : tester aux bords (23 h, minuit, 31/12) avec un `now` injecté. Correctif écrit dans la refonte et nécessaire en production : le reporter sur main (vérifier `git branch -r --contains <sha>`).

## [2026-12-02] Nouveau CRI : champs du CRI précédent affichés, CRI soumis sans client
- **Symptôme** : ouvrir un CRI, quitter, « Nouveau CRI Service/Projet » → « Nom du client », contact, téléphone, e-mail, ticket, dates, description… du CRI précédent affichés, alors que `currentCri` est vide (nouvel id). Idem à l'édition : CRI chargé en moins d'une image → champs vides ou du CRI précédent.
- **Conséquence réelle** :
  - Validation FormBuilder passée sur les valeurs affichées (« Nom requis » satisfait), mais `submit()` envoie le modèle : CRI enregistré **sans nom de client** ni contact (l'API accepte `ClientName` vide), dates/heures = maintenant et non celles affichées. Pas d'écrasement du CRI précédent (id neuf).
  - Écrasement possible, lui : `loadCri` en échec (CRI introuvable, hors ligne) gardait le CRI précédent dans l'état → formulaire « Modifier » de **l'autre** CRI, enregistré sous son id.
- **Cause** : `criServiceFormProvider` / `criProjetFormProvider` survivent aux pages (jamais réinitialisés), et `_initForm` ne peut tourner qu'après la première image (Riverpod interdit de modifier un fournisseur pendant le build). La première image construisait le `FormBuilder` sur l'état précédent ; un champ FormBuilder ne relit jamais `initialValue` ensuite. `loadCri` non attendu → contrôleurs adresse/ville remplis avant le chargement.
- **Correctif** :
  - Pages (`cri_service_form_page.dart`, `cri_projet_form_page.dart`) : `_ready` — écran de chargement tant que la page n'a pas initialisé le fournisseur ; `_initForm` attend `loadCri`, puis remplit les contrôleurs. `currentCri` nul après chargement → `CriFormErrorScaffold` (aucun formulaire).
  - Contrôleurs : `loadCri` repart d'un état neuf (`const Cri…FormState(isLoading: true)`), plus de CRI précédent en cas d'échec.
  - Test : `test/widgets/cri_form_reinit_test.dart` (relecture d'un CRI, nouveau CRI après un autre, CRI introuvable après un autre — Service et Projet).
- **Prévention** : un `FormBuilder` ne se construit que sur l'état que **cette** page a initialisé. Fournisseur d'état partagé entre pages = le réinitialiser avant d'afficher, jamais compter sur `initialValue` pour suivre l'état. Les `key`/`name` propres au CRI (`followUpComments-${cri.id}`, entrée du 30/11) deviennent redondants.

## [2026-12-02] `MigrationSnapshotTests` rouge au hasard (~1 fois sur 5), y compris sur main intact
- **Symptôme** : `CompiledModel_MatchesMigrationSnapshot` échoue (`HasPendingModelChanges()` vrai) sur une partie des `dotnet test -c Release`, sans modification du modèle. 4 échecs sur 15 exécutions observés sur main, machine chargée ; 0 sur 45 machine au repos : course dépendante de l'ordonnancement.
- **Cause** : Npgsql lit `Npgsql.EnableLegacyTimestampBehavior` **une seule fois, dans un champ statique**, au premier usage dans le processus. Le test posait le commutateur lui-même, mais xUnit exécute les classes en parallèle : quand `StatsSqlTranslationTests` (vrai fournisseur Npgsql) chargeait Npgsql d'abord, la valeur `false` était figée → colonnes `timestamp with time zone` au lieu de `timestamp` → écart avec le snapshot (généré avec le commutateur actif, comme `Program.cs`). Prouvé par un test forçant l'ordre (requête Npgsql, puis commutateur, puis comparaison) : échec systématique, même avec un fournisseur de services EF neuf (`EnableServiceProviderCaching(false)`) → c'est bien l'état statique Npgsql, pas le cache EF.
- **Correctif** : `NovadisApi.Tests/TestAssemblyInitializer.cs` — `[ModuleInitializer]` qui pose le commutateur avant tout test. `MigrationSnapshotTests` ne le pose plus : il **vérifie** qu'il est actif (échoue si l'initialiseur disparaît). Effet de bord voulu : `StatsSqlTranslationTests` traduit désormais le SQL avec le même comportement de dates que la production.
- **Prévention** : un `AppContext.SetSwitch` lu par une bibliothèque (Npgsql, etc.) ne se pose jamais dans un test : uniquement dans l'initialiseur de module du projet de tests, miroir de `Program.cs`. Tout nouveau commutateur ajouté dans `Program.cs` doit y être reporté.

## [2026-12-01] Web : déploiement Vercel réussi, domaine resté sur l'ancienne version
- **Symptôme** : `Deploy to Vercel` en succès (09/11, puis 01/12), mais `www.cri-novadis.tech` servait toujours le build du 25/09 ; les en-têtes de sécurité du 09/11 n'étaient pas en ligne.
- **Cause** : projet Vercel `cri-novadis` avec `autoAssignCustomDomains = false` : un déploiement de production n'est attaché au domaine qu'après promotion.
- **Correctif** : promotion manuelle du déploiement du 01/12 (`vercel promote`) ; procédure dans `deployment.md` § Web : promouvoir le déploiement.
- **Prévention** : après tout déploiement web, comparer l'ETag de `main.dart.js` sur le domaine ; un run vert ne prouve pas la mise en ligne.

## [2026-11-30] Résultat d'un CRI non saisissable depuis le 27/04 : tout service « Non résolu », statistiques fausses
- **Symptôme** : Vue Globale à 0 résolue, « services non résolus depuis plus de 14 jours » presque tous ; case « Terminée » grisée, projet toujours « En cours ». PDF : « Terminée » déduite (ni À suivre, ni devis, ni facturable), donc fausse sur un CRI terminé avec devis ou facturable. Taux Excel divisé par projets et brouillons.
- **Cause** : commit `78cf408` (27/04/2026) a retiré les onglets Résultat / Suivi sans reporter le champ ; `CriServiceModel.empty` posait `nonResolu`.
- **Correctif** :
  - Vocabulaire du CRI papier : service Terminée / À suivre + motif, projet En cours / Terminé, « Reste à faire ». La case « À suivre » fait foi : `ResolutionStatus.reconcile` (app), `CriStatuses.NormalizeResolution` (API, anciens APK compris) ; case et statut toujours cohérents en base.
  - Anciens CRI : `partiellementResolu`, `enAttentePieces`, `escaladeNiveau2`, et `nonResolu` créé avant le 27/04 restent à suivre même sans la case (`isAncienChoix` / `IsAncienChoix`) : rouverts et réenregistrés, ils ne changent pas de sens.
  - Stats, résumé de site, Excel : services seulement, brouillons exclus (`StatsFilter.Apply`). Données : `backend/sql/2026-11-17_cri_statuts_papier_{1,2,3}_*.sql` (aperçu en lecture seule, mise à jour, retour arrière).
- **Pièges rencontrés** :
  - Script rejoué : « aSuivre » sans la case relu Terminée → le script et l'API alignent la case sur le statut (les CRI concernés s'ajoutent aux récurrences).
  - « Reste à faire » long : chassait les signatures de la page unique du PDF → 300 caractères à la saisie, 3 lignes dans le PDF.
  - Nouveau CRI ouvert après un autre : l'état précédent est encore là à la première image → `key` et `name` propres au CRI pour les nouveaux champs. Cause racine corrigée le 02/12/2026 (entrée ci-dessus).
- **Limites** : un motif est perdu (pas l'état) si un ancien APK réenregistre le CRI ; l'étape 2 ne modifie pas le JSON `Data` (une décision de relecture ne tient qu'après réenregistrement dans l'app).
- **Prévention** : retirer une étape de formulaire = vérifier que chaque champ lu par les stats reste saisissable (`cri_etat_form_test.dart`). Un statut nouveau passe par `CriStatuses` (API) et les enums Drift (app), jamais une chaîne en dur. Un script de données se teste rejoué deux fois.

## [2026-09-25] Dashboard : « Test » et « test » comptés comme deux sites, carte vide pour les sites saisis librement
- **Symptôme** : onglet Sites avec « Test » et « test » séparés ; carte des sites sans aucun marqueur, « 10 sites non localisés ».
- **Cause** : les stats regroupaient les sites sur le texte exact de `ClientSite`. Un CRI n'est rattaché au référentiel (`SiteID`) que si son nom est **identique** à `Sites.NomDuSite` (`CRIController.ResolveRelations`) : les sites saisis librement n'ont ni `SiteID` ni coordonnées.
- **Correctif** : `SiteNames.Key` (trim + minuscules) pour tous les regroupements, et la même règle en SQL dans `StatsFilter` (`lower(btrim(...))`) ; repli de localisation par l'adresse du CRI via le cache `AdressesGeocodees` (migration CLI `AddAdressesGeocodees`). Tests : `SiteGroupingTests`.
- **Prévention** : toute agrégation par site passe par `SiteNames` — jamais `GroupBy(c => c.ClientSite)` brut. Jamais d'appel au géocodeur à la lecture des stats : uniquement via `POST /api/sites/geocode` ou l'import.

## [2026-09-25] Dashboard : KPI hors période, bornes exclusives, courbe technicien toujours à 0
- **Symptôme** : vue technicien du dashboard — « Réalisées » pouvait dépasser « Interventions » ; « Prévues » toujours à 0 ; courbe d'évolution figée sur 6 mois quel que soit le filtre ; interventions du 1er du mois absentes de la courbe ; page technicien (admin) : courbe hebdomadaire toujours plate, email inventé (`prenom.nom@novadis.fr`), ponctualité fixe à 90 %.
- **Cause** :
  - `DashboardRepository` comptait réalisées / en cours sur **tout l'historique**, le total sur la période.
  - Filtres `isAfter(début)` alors que les dates d'intervention sont saisies à minuit → le premier jour exclu ; fenêtres glissantes à l'heure près (`now - n jours`).
  - `plannedInterventions` et `WorkloadData.interventionCount` jamais renseignés (valeur par défaut 0), alors que le graphique trace `interventionCount`.
  - Valeurs de maquette restées en dur (`punctualityRate: 90`, email reconstruit à partir du nom).
- **Correctif** : `DashboardPeriod.contains()` / `previousContains()` (`[minuit J-(n-1), minuit J+1[`), seul filtre utilisé par `KpiCalculatorService` ; réalisées / non terminées / taux dérivés du même total ; carte « Prévues » → « Sites actifs » ; courbe jour par jour sur la période (7 jours minimum) ; charge hebdomadaire services + projets, semaines alignées sur le lundi 00:00 ; valeurs non mesurables à `null` (affichées « — »). API : `TotalInterventions` (nom juste de `TotalCeMois`, conservé). Tests : `kpi_calculator_service_test.dart`, `GlobalStatsPeriodTests`.
- **Prévention** : filtrer une période uniquement via `DashboardPeriod.contains()` — jamais `isAfter(start)`. Un champ de modèle avec valeur par défaut (`= 0`) doit être renseigné ou supprimé, pas laissé à sa valeur par défaut. Jamais de valeur inventée dans un KPI : `null` et « — ».

## [2026-09-24] Déploiement .NET 10 annulé par le retour arrière — modèle EF différent en Release
- **Symptôme** : premier déploiement de l'API EF Core 10 (étape 4.3). Le conteneur ne démarre pas (502 Cloudflare pendant 150 s) ; `deploy-remote.sh` revient automatiquement sur l'image précédente — production rétablie sans intervention. Localement, la même version démarrait et passait `verify-phase1.py` (43/43).
- **Cause** : `AuthAttempt.PlainCode` (OTP en clair, pour un endpoint de dev) était déclarée sous `#if DEBUG`. Le snapshot des migrations, généré en Debug, la contient ; le build **Release** de production ne l'a pas. EF Core 8 ignorait l'écart ; **EF Core 9+ lève `PendingModelChangesWarning` en erreur dans `Migrate()`** → exception au démarrage. Toutes les vérifications locales tournaient en Debug (`dotnet test`, `dotnet ef migrations has-pending-model-changes`, API lancée depuis `bin/Debug`) : l'écart était invisible. Reproduit avec l'image Docker (Release) en `ASPNETCORE_ENVIRONMENT=Production` sur une base migrée par la version précédente.
- **Correctif** : propriété, affectation et endpoint `GET /auth/dev/get-code` supprimés (le code OTP reste journalisé en Debug) ; migration `RemoveAuthAttemptPlainCode` générée par la CLI (`DropColumn`, colonne toujours vide en production). Test `MigrationSnapshotTests` : `HasPendingModelChanges()` sur le modèle compilé — **échoue en Release sans le correctif, passe en Debug** : la CI (Release) l'aurait bloqué.
- **Prévention** : jamais de compilation conditionnelle sur le modèle EF. **Valider une montée de version du backend avec l'image Docker (Release) en environnement Production**, pas avec le build Debug local. Le retour arrière automatique (étape 3.2) a transformé ce qui aurait été une panne en incident sans effet : ne jamais le contourner.

## [2026-09-24] Photos de CRI perdues à la synchronisation — CRI marqué « synced » sans ses photos
- **Symptôme** : risque de perte de données identifié par l'audit (étape 4.2 du plan). Un CRI dont l'envoi des photos échouait passait « synced » : les photos restaient sur l'appareil et n'étaient **jamais** renvoyées, sans aucun signal.
- **Cause** : quatre défauts cumulés.
  1. `catch (_) {}` autour de `uploadPhotos` dans `SyncService` **et** dans les deux contrôleurs de formulaire (soumission en ligne) : l'échec était avalé, puis `syncStatus: 'synced'` écrit.
  2. L'envoi héritait des délais Dio globaux (10 s d'envoi), taillés pour du JSON : quelques Mo de photos en 4G terrain les dépassaient régulièrement — la cause d'échec la plus probable, masquée par (1).
  3. Côté serveur, un fichier > 10 Mo ou d'un type inattendu était ignoré (`continue`) avec une réponse **200** : l'app le croyait envoyé.
  4. Aucune déduplication : rejouer l'envoi (nécessaire pour corriger 1) aurait dupliqué les photos déjà reçues.
- **Correctif** : suppression des `catch (_) {}` — un échec de photos laisse le CRI « pending », rejoué par `SyncService` (recul exponentiel existant) ; délais dédiés à l'envoi (3 min / 1 min) ; `ApiException` pour que le motif d'un refus s'affiche sur la carte. Serveur : validation de tous les fichiers **avant** écriture, 400 motivé (nom du fichier, taille ou type) ; photo déjà enregistrée pour le CRI (même nom, même taille) ignorée → rejeu idempotent. Tests : `test/services/sync_service_test.dart` (6 cas, dont 3 échouent sur l'ancien code) et `PhotoUploadTests` (3 échouent sur l'ancien code).
- **Prévention** : **un `catch (_) {}` sur une écriture réseau est une perte de données en attente** — un échec doit soit remonter, soit laisser l'élément dans la file de rejeu. Tout envoi rejouable doit être idempotent côté serveur. Et jamais de 200 sur une requête partiellement ignorée. Les APK antérieurs gardent l'ancien comportement (catch côté client) : les photos déjà « perdues » restent sur les appareils concernés.

## [2026-09-24] Extension `unaccent` créée par aucune migration — recherche de sites KO sur base neuve
- **Symptôme** : risque latent, découvert en préparant l'étape 4.4. Sur une base provisionnée par les migrations (environnement neuf, reprise après sinistre sans dump), `GET /api/Sites/search` échouait : `function unaccent(text) does not exist`. En production, l'extension avait été créée à la main.
- **Cause** : `NovadisDbContext` mappe `Unaccent()` sur la fonction PostgreSQL `unaccent` (`HasDbFunction`), mais rien ne déclarait l'extension. Même famille que l'incident des migrations du 2026-09-07 : un état de production obtenu hors migrations, invisible tant que la base n'est pas reconstruite.
- **Correctif** : `modelBuilder.HasPostgresExtension("unaccent")` (et `pg_trgm`), migration `AddSearchExtensionsAndTrigramIndexes` générée par la CLI — `CREATE EXTENSION IF NOT EXISTS`, sans effet là où elle existe déjà. Vérifié sur base neuve : `unaccent('Évry')` répond.
- **Prévention** : toute fonction ou extension PostgreSQL utilisée par le code (`HasDbFunction`, `EF.Functions.*` spécifiques) doit être déclarée dans le modèle. Test de contrôle : migrer une base vide et exercer les endpoints de recherche.

## [2026-09-24] Policy `TechnicianOrAdmin` jamais appliquée + rôle inconnu traité en technicien
- **Symptôme** : risque latent, découvert en préparant le rôle Superviseur. Tout compte authentifié, quel que soit son rôle, pouvait créer / modifier des CRI : `CRIController`, `ExportController`, `ExportedDocumentsController`, `SitesController`… n'avaient que `[Authorize]`. `docs/architecture.md` affirmait pourtant « TechnicianOrAdmin ».
- **Cause** : policy déclarée dans `Program.cs` mais référencée nulle part ; droits exprimés par ~15 `IsInRole("Admin")` épars + un filtre maison `RoleAuthorizeAttribute`. En parallèle, `UserRoleExtensions.FromString` (back) et `UserRole.fromString` (front) repliaient toute valeur inconnue sur Technician → un rôle mal saisi (ou un nouveau rôle avant mise à jour du code) donnait le droit de créer des CRI.
- **Correctif** :
  - `Authorization/Capabilities.cs` : 9 capacités + `RolesByCapability`, une policy générée par capacité ; `[Authorize(Policy = CriCreate)]` sur toutes les écritures CRI ; `User.HasCapability()` pour les contrôles de propriété. `RoleAuthorizeAttribute` supprimé.
  - `FromString` → `null` pour l'inconnu ; `User.CanSignIn()` refuse la connexion ; front : écran « Rôle non pris en charge ».
  - Miroir front `core/constants/permissions.dart`, `hasPermission()` partout.
  - Tests : `AuthorizationMatrixTests`, `SupervisorAuthorizationTests`, `test/core/permissions_test.dart`.
- **Prévention** : une policy déclarée doit être **utilisée et testée** (test 403 par capacité). Jamais de repli silencieux vers un rôle doté de droits d'écriture. Ajouter une capacité = back + front + test (cf. `conventions.md`).

## [2026-09-24] Rôle « Technicien » / « Technician » incohérent + carte CRI dupliquée
- **Symptôme** : risque latent, pas de panne constatée. Un compte stocké avec `Role = 'Technicien'` avait accès à `/api/personal` mais recevait 403 partout ailleurs (policies `TechnicianOrAdmin` = `"Technician"` seulement). Côté Flutter, `rolePermissions` était indexé sur `'Technicien'` alors que l'API renvoie `'Technician'` → un technicien n'avait **aucune** permission (sans effet visible : `ProtectedRoute` n'est utilisé nulle part).
- **Cause** : `backend/database/migration_roles.sql` convertissait `Technician` → `Technicien` (sens inverse du code). Tolérances éparpillées (`PersonalStatsController`, `User.IsTechnician`, `GlobalStatsService`) au lieu d'une normalisation unique ; `JwtService` émettait `user.Role` brut.
- **Correctif** :
  - `UserRoleExtensions.Normalize()` ; appliqué au claim JWT (`JwtService`) et à tous les `UserDto.Role` (`AuthService`, `UsersController`, `GlobalStatsService`).
  - `PersonalStatsController` : `[RoleAuthorize("Technician", "Admin")]`.
  - `migration_roles.sql` réécrit (PostgreSQL, idempotent) : normalise vers `Technician` / `Admin`.
  - Flutter : `UserRole.technicien = 'Technician'` + repli `'Technicien'` dans `PermissionsService`.
  - Carte CRI factorisée : `features/history/widgets/cri_card.dart` (`CriCard`, `criModelFromMap`, `deleteCriDraft`) utilisée par `personal_history_screen.dart` et `global_history_screen.dart`. Chaque écran garde sa logique de droits (fiche détail, suppression serveur).
- **Prévention** : rôles canoniques uniquement `Technician` / `Admin` ; tout rôle lu en base passe par `Normalize()`. Une seule carte CRI : toute évolution va dans `CriCard`, jamais dans les écrans.

## [2026-09-21] Brouillons non supprimables par les techniciens + badge « Non synchronisé » figé au retour du réseau

Deux signalements terrain distincts, même racine d'analyse : l'écran technicien n'a jamais été aligné sur l'écran admin, et rien ne recharge une liste déjà construite.

### A. Icône poubelle absente chez les techniciens
- **Symptôme** : plusieurs techniciens ne peuvent pas supprimer leurs brouillons — aucune icône de suppression sur leurs cartes. Le problème ne se reproduit pas pour un compte admin.
- **Cause** : la suppression n'existait que dans `screens/admin/global_history_screen.dart` (`_buildGlobalCriCard`, boutons `_deleteDraft` / `_deleteRemoteCri`). `screens/technician/personal_history_screen.dart` (`_buildCriCard`, onglet « Mes CRI ») n'a **jamais** eu de bouton de suppression — seulement un chevron. Rien à voir avec un rôle, une permission ou la taille d'écran : les deux écrans sont deux implémentations parallèles de la même carte, et la fonctionnalité n'a été ajoutée que d'un côté. L'accueil (`personal_home_screen.dart`, « Brouillons à compléter ») n'en a pas non plus.
- **Correctif** : `_deleteDraft` + bouton `IconButton` (affiché si `isDraft`) dans `personal_history_screen.dart`, calqués sur la version admin. La suppression vise **local + serveur** : `saveDraft()` pousse le brouillon côté serveur dès qu'il y a du réseau, or l'accueil lit ses brouillons depuis le serveur (`getPersonalCRIs(filter: 'in_progress')`) alors que « Mes CRI » les lit en base locale — supprimer uniquement en local faisait réapparaître le brouillon dans les compteurs. `DELETE /CRI/{id}` est autorisé au propriétaire (`CRIController.DeleteCRI`). L'appel distant est *best-effort* (hors ligne, le local part quand même). Même correction appliquée à l'admin, qui ne supprimait qu'en local.
- **Prévention** : **`personal_history_screen.dart` et `global_history_screen.dart` sont deux copies de la même carte CRI** — toute fonctionnalité ajoutée à l'une doit être répliquée dans l'autre ou factorisée dans un widget partagé (même règle que pour les deux pages de formulaire Service/Projet, cf. entrée du même jour). Corollaire : **une entité qui vit en deux exemplaires (base locale + serveur) se supprime des deux côtés** — sinon la copie survivante revient par l'écran qui lit l'autre source.

### B. Statut « Non synchronisé » qui ne retombe pas au retour de la connexion
- **Symptôme** : un CRI soumis hors ligne garde son badge « Non synchronisé » alors que le réseau est revenu ; il ne bascule qu'après un pull-to-refresh manuel ou un redémarrage de l'app.
- **Cause** : deux défauts cumulés.
  1. **Rien ne recharge les listes.** `SyncService.syncPendingCris()` met bien la ligne locale à `syncStatus: 'synced'`, mais les écrans (`personal_history_screen`, `personal_home_screen`, `global_history_screen`) chargent leurs données dans `initState` **uniquement**. Ils vivent dans un `IndexedStack` (`core/widgets/responsive_scaffold.dart`) : changer d'onglet ne reconstruit pas l'écran, `initState` ne rejoue pas. L'état affiché était donc un instantané figé, correct en base et faux à l'écran. `pendingCriCountProvider` existait mais n'était lu par personne.
  2. **Une seule tentative, jamais rejouée.** Les déclencheurs étaient le démarrage de l'app et `onConnectivityChanged`. Or (a) un événement de connectivité signale l'interface réseau montée, pas une route utilisable — une passe déclenchée à cet instant échoue souvent (DNS/route pas prêts), et plus rien ne la rejouait ; (b) l'OS ne délivre pas ces événements à une app en arrière-plan, donc un réseau revenu pendant que le téléphone dormait n'était vu par personne.
- **Correctif** (`services/sync_service.dart`) :
  - `syncTickProvider` (`StateProvider<int>`) incrémenté à chaque passe ayant synchronisé ≥ 1 CRI ; les trois écrans l'écoutent via `ref.listen` dans `build` et rechargent.
  - `SyncService with WidgetsBindingObserver` → passe de synchronisation au retour de l'app au premier plan (`AppLifecycleState.resumed`).
  - Relance périodique (`Timer.periodic`, 2 min) qui ne part que s'il reste des CRI en attente (`_syncIfPending`), avec recul exponentiel après échecs consécutifs (plafond ≈ 32 min), remis à zéro au changement de réseau, au retour au premier plan et à la première réussite — un CRI durablement refusé par le serveur ne doit pas repartir toutes les 2 min avec ses signatures et ses photos.
  - Délai de grâce de 3 s après un événement « connecté » avant la première tentative.
- **Prévention** :
  - **Un écran dans un `IndexedStack` ne se recharge jamais seul** : toute donnée modifiée par un service en arrière-plan doit être poussée par un provider écouté (`ref.listen` / `watch`), jamais supposée relue au changement d'onglet. Ne pas confondre « la base est à jour » et « l'écran est à jour ».
  - **Un événement de connectivité n'est pas une preuve d'accès réseau** : toujours prévoir une relance après échec, jamais une tentative unique sur événement.
  - **Tout mécanisme de rattrapage doit avoir un déclencheur sur `AppLifecycleState.resumed`** : sur mobile, les événements système ne parviennent pas à une app en arrière-plan.
  - Tout réessai automatique sur données volumineuses (signatures, photos) doit être borné par un recul exponentiel.

### C. Motif d'un refus serveur invisible (corollaire de B)
- **Symptôme** : un CRI refusé par le serveur pour son *contenu* (champ hors format, droits insuffisants) reste « Non synchronisé » indéfiniment. Le technicien attend un retour de réseau qui ne changera rien, et le motif ne part qu'en `debugPrint` — invisible en production. Pire, le message affiché à la soumission annonçait « Pas de réseau » dans ce cas aussi.
- **Cause** : `CriRemoteRepository._handleError` renvoyait une **`String`**. Le message survivait, le **code HTTP disparaissait** — impossible pour le `SyncService` de distinguer « le réseau n'est pas là, ça repartira » de « le serveur a refusé, ça ne repartira jamais ». Les deux cas étaient traités comme un échec réseau.
- **Correctif** :
  - `core/network/api_exception.dart` (nouveau) : `ApiException` porte `message` **et** `statusCode`, avec `isPermanent` = 4xx sauf `401` (l'intercepteur Dio rafraîchit le jeton et rejoue), `408` et `429` (réessayables). `toString()` renvoie le message brut, les écrans qui interpolent `'Erreur: $e'` sont inchangés. Couvert par `test/core/api_exception_test.dart`.
  - `SyncService` : `syncFailuresProvider` (`Map<criId, motif>`, en mémoire) alimenté aux seuls échecs définitifs et purgé à la réussite **ou à un échec réseau** — un échec réseau ne dit rien du contenu, laisser l'ancien motif affiché induirait en erreur. `retryNow()` pour le réessai manuel (court-circuite le recul exponentiel).
  - Cartes d'historique (les deux écrans) : badge « Sync. refusée » rouge + icône d'info à la place de « Non synchronisé », cliquable → `showSyncFailureDialog` (`features/history/widgets/sync_failure_notice.dart`, **partagé** entre les deux écrans) avec le motif serveur et un bouton « Réessayer ».
  - Les deux contrôleurs de formulaire distinguent le refus définitif du simple hors-ligne dans le message de soumission.
- **Prévention** : **un dépôt ne doit jamais aplatir une erreur HTTP en `String`** — le code de statut est l'information qui décide du comportement en aval (réessayer ou non, afficher ou non). Corollaire : **tout mécanisme de rattrapage silencieux doit avoir une sortie visible** ; une file d'attente qui échoue sans jamais rien dire est indiscernable d'une file qui progresse. `stats_api_service.dart` et `auth_service.dart` ont toujours leur propre `_handleError` renvoyant une `String` — à basculer sur `ApiException` au prochain passage.

## [2026-09-21] CRI Projet impossible à soumettre — nom du technicien en saisie libre, contrôlé d'un seul côté
- **Symptôme** : un technicien soumet ses CRI Service sans problème, mais ses CRI Projet restent bloqués à la validation du formulaire — aucun `POST /CRI`, donc CRI absent de « Tous les CRI » **et** de la liste d'export PDF (`Documents` → « Exporter CRI en PDF »). Aucune erreur serveur : le blocage est purement côté formulaire.
- **Cause** : le champ « Techniciens intervenants » était un `FormBuilderTextField` **en saisie libre** dans les deux formulaires, mais validé de façon **asymétrique** :
  - `cri_projet_form_page.dart` : liste blanche à **comparaison exacte** (`toLowerCase()` + `trim()` seulement) contre `state.knownTechnicians` (issu de `GET /Users/technicians`, format `Prénom Nom`) → `Nom Prénom` refusé avec « Technicien "X" inconnu ».
  - `cri_service_form_page.dart` : `FormBuilderValidators.required` seul → n'importe quelle chaîne passait.
  L'inversion vient de la divergence entre les **deux sources du nom**, qui utilisent pourtant le même ordre dans le code : la liste de référence (`getTechnicians()`, `cri_remote_repository.dart`) est lue en direct, alors que le préremplissage (`currentTechnicianNameProvider` → `userNameProvider`) sort du **secure storage écrit au login** (`auth_service.dart`). Nom/prénom corrigés ou permutés dans la table `Users` après la dernière connexion → le cache reste périmé jusqu'au prochain `logout`/`login`, une mise à jour de l'app ne le purge pas.
- **Correctif** :
  - `features/cri_form/widgets/technician_field.dart` (nouveau) : `TechnicianField`, liste déroulante (`FormBuilderDropdown<String>`) alimentée par `knownTechnicians`. Plus de saisie libre → l'ordre du nom ne peut plus diverger. Valeur courante absente de la liste (CRI antérieur, technicien désactivé) ajoutée comme option pour ne rien perdre et éviter l'assertion du `Dropdown`. Repli en `FormBuilderTextField` quand la liste est vide (hors ligne).
  - `cri_service_controller.dart` : ajout de `knownTechnicians` à l'état + `loadTechnicians()`, appelé dans `initNewForm` et les deux branches de `loadCri` — le formulaire Service n'avait aucune liste de référence.
  - Les deux pages de formulaire utilisent `TechnicianField` ; la liste blanche à comparaison exacte du Projet est supprimée (devenue inutile).
- **Prévention** :
  - **Ne jamais valider une saisie libre contre une liste serveur par égalité de chaînes** : proposer la liste (dropdown / autocomplete) plutôt que rejeter après coup.
  - **Un même champ métier doit avoir le même niveau de validation dans les deux formulaires** (Service / Projet). Toute règle ajoutée d'un côté est à répliquer ou à factoriser dans un widget partagé — ces deux pages divergent facilement.
  - **Une identité mise en cache au login est périmée par nature** : la rafraîchir depuis `GET /Users/me`, ou ne jamais s'en servir comme clé de comparaison. (Non fait ici — le dropdown rend le point sans effet sur ce champ, mais `userNameProvider` reste alimenté par le cache du login.)
  - Corollaire d'exploitation : un CRI invisible dans les listes n'a pas forcément échoué à la synchro — **vérifier d'abord qu'il a été soumis**, le formulaire peut n'avoir jamais validé.

## [2026-09-07] Migrations écrites à la main, invisibles pour EF — base neuve inexploitable

- **Symptôme** : aucun en production, et c'est ce qui rend le défaut redoutable. Au déploiement, l'API journalisait `Applying pending database migrations...` puis `Database migrations applied successfully` — sur un travail **nul**. La colonne `Priority` restait en base malgré une migration censée la supprimer. `dotnet ef migrations list` ne renvoyait qu'`InitialCreate`, alors que `Data/Migrations/` contenait trois fichiers.
- **Cause** : `20260624000000_AddUserSavedSignature.cs` et `20260730121446_RemoveCriServicePriority.cs` avaient été écrits **à la main**, sans fichier `.Designer.cs`. Or EF Core découvre les migrations par l'attribut `[Migration("…")]`, généré précisément dans ce fichier. Sans lui, une classe qui hérite de `Migration` n'est pas une migration : EF ne l'a jamais vue, jamais exécutée, et signalait un succès parce qu'il n'avait effectivement rien à faire. Indice visible dès la lecture du répertoire : `20260624000000` se termine par six zéros, là où la CLI produit un horodatage réel (`20260527092951`). Deux écarts opposés en découlaient — en production `SavedSignature` avait été ajoutée directement en base et `Priority` jamais supprimée ; sur une **base neuve**, `InitialCreate` crée `Priority` et ignore `SavedSignature`, donc `PUT /api/users/me/signature` échouait. Un environnement provisionné à neuf, ou une reprise après sinistre, produisait une base cassée — le scénario le plus coûteux possible.
- **Correctif** : suppression des deux fichiers inertes, puis migration `20260907144312_SyncSchemaWithModel` **générée par la CLI**, donc pourvue de son `.Designer.cs` et de son attribut. Son SQL est idempotent (`ADD COLUMN IF NOT EXISTS`, `DROP INDEX IF EXISTS`, `DROP COLUMN IF EXISTS`) afin de couvrir d'un même code la production et une base neuve, et purge la ligne d'historique orpheline laissée par l'ancienne migration manuelle. Le tout dans une transaction. Écarté volontairement : les 21 `AlterColumn` `timestamptz → timestamp` que le scaffolding proposait, conséquence de `Npgsql.EnableLegacyTimestampBehavior` (`Program.cs:23`) actif au design-time ; les appliquer réécrirait toutes les colonnes de dates et ferait perdre l'information de fuseau, pour un écart antérieur et sans effet à l'exécution.
- **Prévention** : **ne jamais écrire un fichier de migration à la main.** Toujours passer par `dotnet ef migrations add`, qui génère le `.Designer.cs` porteur de `[Migration]` et met à jour le snapshot. Un fichier de migration sans `.Designer.cs` jumeau est du code mort qui ne s'exécutera jamais. Contrôle avant tout déploiement touchant au backend : `dotnet ef migrations list` doit afficher **autant d'entrées que de fichiers** dans `Data/Migrations/` — un écart signale des migrations fantômes. Corollaire : un message « migrations applied successfully » ne prouve rien ; ce qui prouve, c'est l'état du schéma après coup. Enfin, toute modification passée directement en base doit être régularisée par une vraie migration idempotente, jamais par un `INSERT` dans `__EFMigrationsHistory` seul.

## [2026-09-07] Gel complet du VPS — hôte injoignable, conteneurs non redémarrés

> ⚠️ **Date et symptôme observé à confirmer** (entrée rédigée a posteriori lors de l'audit du
> 2026-09-07 ; l'incident lui-même n'avait pas été journalisé). La cause ci-dessous est
> l'explication mécanique la plus plausible au vu du code, **pas** une cause racine confirmée
> par des métriques de l'incident.

- **Symptôme** : VPS entièrement injoignable (API, SSH), sans redémarrage automatique des conteneurs malgré `restart: always`. Reprise uniquement après redémarrage matériel côté hébergeur.
- **Cause (hypothèse)** : `docker-compose.yml` ne fixait **aucune limite de ressources** sur le service `api`. Or `XlsxExportService.GeneratePeriodAsync` (`range=year`, profil Admin) charge l'année courante **et** l'année précédente en entités complètes — `Data` JSON + signatures base64 incluses —, construit un `XLWorkbook`, y insère des images ScottPlot, sérialise dans un `MemoryStream`, puis en tire un `byte[]` : plusieurs copies intégrales de la charge coexistent en mémoire. Sans plafond, un dépassement ne tue pas le conteneur, il consomme la mémoire de l'**hôte** — d'où un gel de la machine plutôt qu'un simple échec de requête. Le swap actif aggrave le tableau : la machine rame sans jamais déclencher l'OOM killer.
- **Correctif** : `mem_limit: 1g` + `memswap_limit: 1g` (swap désactivé) + `cpus: 1.5` sur `api`, `mem_limit: 768m` + `shm_size: 256m` sur `db`. Ajout d'un `healthcheck` sur `api` (`curl` sur `/api/health/live`, installé dans l'étape runtime du `Dockerfile`) pour que Docker redémarre une API bloquée mais encore vivante. Réduction de l'empreinte de l'export elle-même prévue en phase 4 du plan de remédiation (agrégations SQL, projection sans signatures).
- **Prévention** : **tout service conteneurisé en production doit avoir un `mem_limit` explicite**, avec `memswap_limit` de même valeur. Sans plafond, un incident applicatif devient un incident machine, et le `restart: always` ne sert à rien puisque Docker lui-même est privé de ressources. Corollaire : tout traitement chargeant un jeu de données non borné en mémoire (export, statistiques, rapport) doit être borné côté requête (pagination, projection) **et** côté conteneur.

## [2026-09-07] Panne API non détectée — signalée par les utilisateurs, pas par le monitoring

> ⚠️ **Date et durée à confirmer** (entrée rédigée a posteriori lors de l'audit du 2026-09-07).

- **Symptôme** : API indisponible pendant une durée non mesurée ; la panne a été remontée par les techniciens sur le terrain, aucune alerte n'ayant été émise.
- **Cause** : la sonde de *readiness* `GET /api/health` — qui teste la connectivité base, la latence (seuil 500 ms), l'espace disque (seuil 1 Go) et la mémoire du processus, et renvoie `503` en cas de problème — n'était **consommée par personne** : aucune configuration de monitoring dans le dépôt, aucune alerte. Le seul contrôle automatisé était le smoke test de `deploy-api.yml`, qui interroge `/api/health/live` : celui-ci renvoie `200` tant que le processus .NET répond, **même base de données injoignable**. Aucun `healthcheck` Docker n'existait non plus sur le service `api`, donc une API bloquée mais vivante n'était jamais redémarrée.
- **Correctif** : `healthcheck` Docker sur `api` (voir entrée ci-dessus). Mise en place du monitoring externe et extension du smoke test à la sonde de readiness prévues en phase 3 du plan de remédiation.
- **Prévention** : **une sonde n'est utile que si quelque chose la lit**. Distinguer systématiquement *liveness* (le processus répond — sonde de redémarrage) et *readiness* (les dépendances répondent — sonde d'alerte), et ne jamais brancher une alerte de disponibilité sur la seule liveness. Même règle pour les tâches planifiées : une sauvegarde ou un job cron qui cesse silencieusement doit lever une alerte par absence de signal (heartbeat), pas être découvert au moment où l'on en a besoin.

## [2026-07-31] Export XLSX 500 — « Access to the path '/app/export-storage/<userId>' is denied »
- **Symptôme** : `GET /api/export/period.xlsx?...` → `500 Internal Server Error`, message front `Erreur lors de l'export: Exception: Serveur: Access to the path '/app/export-storage/<guid>' is denied.`. Concerne en réalité **tous** les exports (CRI + période), pas seulement le mensuel.
- **Cause** : conséquence directe du correctif précédent (montage `./export-storage:/app/export-storage`). Le dossier hôte créé automatiquement par Docker appartient à **root:root**, alors que le conteneur tourne en `USER app` (**UID/GID 1654**, images .NET 8+, cf. `Dockerfile:21`). Le `chown -R app:app /app` du Dockerfile a lieu **au build** — le bind-mount runtime écrase l'ownership. `LocalFileObjectStorage.UploadAsync` → `Directory.CreateDirectory("/app/export-storage/{userId}/{yyyy}/{MM}")` (clé construite par `ExportController.BuildObjectKey`) → `UnauthorizedAccessException`.
- **Correctif** : côté serveur `sudo chown -R 1654:1654 export-storage logs uploads` puis `docker compose up -d --force-recreate api`. Côté repo : `export-storage` ajouté au `mkdir` du `Dockerfile` (ownership correcte dans l'image, utile si passage à un volume nommé) + commentaire explicite sur les prérequis d'ownership dans `docker-compose.yml`.
- **Prévention** : tout **bind-mount** sur un conteneur non-root doit avoir son dossier hôte pré-créé et `chown` vers l'UID applicatif (1654 pour .NET) **avant** le premier `docker compose up` — un `chown` dans le Dockerfile ne protège que les chemins non montés. Alternative : volume Docker **nommé** (hérite de l'ownership du chemin dans l'image si le volume est vide), au prix d'un accès moins direct pour `backup-server.sh`.

## [2026-07-31] PDF/XLSX exportés introuvables au téléchargement (« Fichier introuvable dans le stockage »)
- **Symptôme** : dans « Mes Documents », certains documents (métadonnées visibles, taille/date OK) renvoient `Erreur à l'ouverture: Exception: Serveur: Fichier introuvable dans le stockage.` au clic/téléchargement (`ExportedDocumentsController.Download` → `FileNotFoundException` catché, `404`).
- **Cause** : `LocalFileObjectStorage` (`backend/src/NovadisApi/Services/Storage/LocalFileObjectStorage.cs`) écrit les binaires sur le filesystem du conteneur, sous `./export-storage` relatif à `ContentRootPath` (donc `/app/export-storage`). `docker-compose.yml` ne montait ce dossier dans **aucun volume** (seuls `./logs` et `./uploads` l'étaient) — contrairement à `postgres_data` (nommé, persistant). À chaque recréation du conteneur `api` (redeploy), `/app/export-storage` repart vide alors que les lignes `ExportedDocuments` en base (persistée, elle) survivent. Tout document uploadé **avant** le dernier redeploy devient irrécupérable ; ceux créés après refonctionnent normalement — ce qui explique le pattern observé (CRI récents de Xavier OK, CRI plus anciens de Rémy/Guillaume en erreur).
- **Correctif** : ajout du volume `./export-storage:/app/export-storage` dans `docker-compose.yml` (service `api`). Nécessite un redeploy (`docker compose up -d --force-recreate api`) sur le serveur pour prendre effet. **Les fichiers déjà perdus ne sont pas récupérables** — seuls les futurs exports seront persistés.
- **Prévention** : tout répertoire écrit par un service de stockage local (`IObjectStorageService`) et destiné à survivre aux redeploys **doit** être monté en volume Docker au même titre que la DB — vérifier systématiquement `docker-compose.yml` lors de l'ajout d'un nouveau chemin d'écriture disque côté backend.

## [2026-07-31] Caractères manquants/mal rendus dans les PDF (œ, —, accents étendus) + suppression du champ « priorité » CRI
- **Symptôme** : dans les PDF générés (`pdf_builder_common.dart`), certains glyphes (ex. « œ »/« Œ », tiret cadratin « — ») apparaissaient absents ou mal rendus. Log de test : `Helvetica has no Unicode support`.
- **Cause** : la police de base du package `pdf` (Helvetica) est limitée à Latin-1 et ne couvre pas Latin Extended-A / ponctuation étendue.
- **Correctif** : ajout des polices Lato (`frontend/assets/fonts/Lato-{Regular,Bold,Italic}.ttf`, déclarées dans `pubspec.yaml`) chargées via `_loadPdfTheme()` (`pdf_builder_common.dart`) et appliquées au `pw.Document(theme: pdfTheme)`, avec fallback silencieux vers Helvetica si le chargement échoue.
- **Changement fonctionnel associé (même commit)** : suppression complète du champ « priorité » du CRI (jugé non pertinent à l'usage) — modèle, DTOs, contrôleur, service de stats/export back ; widget `PriorityChip` et ses tests supprimés front ; migration EF `RemoveCriServicePriority` (`DROP COLUMN Priority` + son index), **irréversible en base sans rollback manuel** (`Down()` du migration recrée la colonne mais les données seront perdues).
- **Prévention** : pour tout ajout de texte contenant des caractères hors Latin-1 dans un PDF (ligatures, tirets typographiques, accents rares), vérifier que le thème `pdfTheme` (police Unicode) est bien appliqué au `pw.Document` — ne jamais utiliser `pw.Document()` sans thème pour du contenu utilisateur libre.

## [2026-07-21] Vulnérabilité Microsoft.Kiota.Abstractions 1.15.2 (CVE-2026-44503)
- **Symptôme** : `dotnet restore/test` émet `warning NU1903` — `Microsoft.Kiota.Abstractions 1.15.2` a une vulnérabilité de gravité élevée (GHSA-7j59-v9qr-6fq9).
- **Cause** : faille du `RedirectHandler` Kiota (< 1.22.0) — ne supprime pas les en-têtes sensibles (`Cookie`, `Proxy-Authorization`, en-têtes custom) lors d'une redirection cross-host/scheme → risque de fuite de cookies/credentials. Paquets Kiota tirés **en transitif** par `Microsoft.Graph 5.65.0` (utilisé par `EmailService` pour l'envoi de mails via Graph SendMail). Le SDK Graph, même en dernière 5.x (5.105.0 → Graph.Core 3.2.5), n'épingle encore que Kiota **1.21.1** < 1.22.0.
- **Correctif** : `backend/src/NovadisApi/NovadisApi.csproj` — bump `Microsoft.Graph` 5.65.0 → **5.105.0** (baseline Kiota 1.21.1 cohérente) + bloc de `PackageReference` directes épinglant **toute la famille Kiota à 1.22.2** (Abstractions, Authentication.Azure, Http.HttpClientLibrary, Serialization.{Json,Form,Text,Multipart}). Build 0 erreur, 47/47 tests OK, `NU1903` disparu.
- **Prévention** : pour neutraliser une vuln dans une dépendance **transitive**, ajouter une `PackageReference` directe vers la version patchée (override NuGet) — ne pas attendre que le paquet parent l'adopte. Épingler la **famille entière** en lockstep pour éviter les mismatch de version binaire. À retirer une fois que le SDK Graph montera nativement à Kiota ≥ 1.22.0.

## [2026-07-20] Lot d'évolutions CRI : logiciel « Autre », édition post-soumission, signature unique, nommage auto, validation email
- **Contexte** : 5 demandes fonctionnelles / vérifications de cohérence.
- **Logiciel « Autre » (CRI Projet)** : ajout du membre `autre` à `enum ProjetSoftware` + champ `customName` sur `SoftwareEntry` (`cri_projet_table.dart`). Saisie manuelle conditionnelle dans `_buildSoftwaresSection` (`cri_projet_form_page.dart`), validée (nom requis si « Autre » coché). Rendu PDF via `SoftwareEntry.displayName` (`pdf_builder_common.dart`). Aucun changement DB (transite par colonne JSON `Data`).
- **Édition d'un CRI soumis** : autorisée **au seul propriétaire**. Back : garde ajoutée dans `CRIController.UpdateCRI` — si `Status == "Submitted"`, refuser sauf propriétaire (pas de dérogation Admin) ; `UpdatedAt` sert de trace. Front : bouton « Modifier » dans `CriDetailsDialog` (`canEdit`/`onEdit`) affiché si propriétaire ; bannière d'avertissement dans les 2 form pages quand `!isDraft` ; `loadCri` fait désormais un **fallback serveur** (`CriRemoteRepository.fetchCriById`) car un CRI soumis peut ne pas exister en base locale.
- **Signature unique multi-techniciens** (option retenue : une seule signature suffit) : suppression du `SignaturePadWidget` par technicien dans la boucle ; un unique pad après la liste des noms (`cri_service_form_page.dart`, `cri_projet_form_page.dart`). Liste `technicianNames` conservée. PDF : noms empilés + une seule signature (`_buildSignatureBlock`). Back inchangé (déjà un seul `TechnicianSignature`).
- **Nommage auto numéro de commande** : si `ticketNumber`/`projectNumber` vide à la soumission → génération `CRI<AAAAMMJJ>_<acronymeSite><nomClient>` (`core/utils/cri_reference.dart`, acronyme dérivé du nom du site, mots vides ignorés). Appliqué dans les `submit()` des 2 contrôleurs, **sans écraser** une saisie manuelle.
- **Validation email** : regex durcie (TLD ≥ 2, pas de points consécutifs ni en bordure) alignée front (`form_validators.dart`) **et** back (`[RegularExpression]` sur `CRIForm.ClientEmail`, remplace `[EmailAddress]` trop permissif).
- **Prévention** :
  - Toute liste à choix fermés destinée à évoluer doit prévoir un membre `autre` + champ libre (pattern `ProjetInterventionType`).
  - Front et back doivent partager **la même** regex de validation (éviter la divergence `[EmailAddress]` .NET « loose » vs regex front).
  - `loadCri` ne doit jamais supposer la présence locale d'un CRI soumis — toujours prévoir le fallback serveur.
  - Ne jamais écraser une valeur saisie par l'utilisateur lors d'une génération automatique (garde `isNotEmpty`).

## [2026-07-16] CRI soumis hors-ligne invisible dans « Tous les CRI » / « Mes Documents »
- **Symptôme** : soumission d'un CRI sans réseau → message orange OK, CRI bien en base locale (visible à l'export, PDF exportable), mais **absent** de « Tous les CRI » (admin) et « Mes Documents » (technicien). Les listes n'affichaient que les CRI serveur de la dernière session en ligne.
- **Cause** : dans les deux écrans d'historique, la fusion des CRI locaux `pending` était placée **après** l'appel serveur dans le **même flux** — `global_history_screen` via un `Future.wait([getAllCRIsWithTechnician, getTechnicians, drafts, pending])`, `personal_history_screen` via `getPersonalCRIs` puis fusion. `getAllCRIsWithTechnician` / `getPersonalCRIs` lèvent une `DioException` hors-ligne (cf. `stats_api_service.dart`) → `Future.wait` rejette / le `try` part au `catch` **avant** la fusion locale, qui n'est donc jamais atteinte. La visibilité du local était de fait **conditionnée à la réussite de l'appel serveur**.
- **Correctif** :
  - `global_history_screen.dart` : charger les CRI locaux (drafts + pending) **toujours** en premier ; appel serveur rendu *best-effort* dans son propre `try/catch` (fallback = affichage local + snackbar « Hors ligne… »).
  - `personal_history_screen.dart` : même schéma — `getPersonalCRIs` best-effort, fusion locale indépendante du réseau.
- **Prévention** : **ne jamais placer une fusion/lecture de données locales derrière un appel réseau dans le même `Future.wait` ou le même `try`** — le local doit se charger indépendamment, le réseau être *best-effort*. Corollaire de la règle du 2026-07-10 : tout état `pending` local doit rester visible **même quand le serveur est injoignable**.
- **Note test (Flutter Web dev)** : tester hors-ligne en **coupant le backend** (`Ctrl+C` sur `dotnet run`), pas via DevTools « Offline » : en debug il n'y a pas de service worker, « Offline » bloque aussi le serveur de dev (`:60997`) → un F5 casse l'app (dino game / `ERR_INTERNET_DISCONNECTED`). Couper le backend laisse `:60997` up (F5 possible) et ne tombe que l'API (`:5200`). Export PDF hors-ligne = normal (rendu client depuis la base locale).

## [2026-07-16] Connexion impossible en local — requêtes `login` annulées à 10 s
- **Symptôme** : en dev web (Chrome), « Une erreur est survenue. Veuillez réessayer. » à la connexion. Onglet Network : requêtes `login` en `(canceled)` à ~10.01 s, `Preflight` en `(pending)`. Backend pourtant démarré.
- **Cause** : `frontend/.env` figeait `API_URL=http://192.168.200.214:5200/api`, mais le DHCP avait réattribué l'IP de la machine (passée à `192.168.200.202`). L'ancienne IP LAN était injoignable → timeout au bout du `connectTimeout` Dio (10 s, cf. `core/network/dio_provider.dart`) → requête annulée.
- **Correctif** : `frontend/.env` → `API_URL=http://localhost:5200/api` (backend sur la même machine). Nécessite un **redémarrage complet** de `flutter run` car `dotenv` charge le `.env` au démarrage (le hot reload ne suffit pas).
- **Prévention** : ne pas figer d'IP LAN dans `.env` pour le dev web — utiliser `localhost`, robuste face aux changements d'IP DHCP. L'IP LAN n'est nécessaire que pour tester sur un device mobile physique (à remettre ponctuellement dans ce cas). Devant un timeout à ~10 s pile sur `login`, suspecter d'abord une `API_URL` injoignable avant la logique applicative.

## [2026-07-10] CRI soumis sur site invisible dans « Tous les CRI » / « Mes Documents »
- **Symptôme** : soumission d'un CRI sur site client → message « enregistré avec succès », mais CRI absent de « Tous les CRI » et « Mes Documents ». Jamais reproduit au bureau.
- **Cause** : échec réseau (pare-feu site, portail captif, 4G faible) sur `POST /CRI` → `submit()` marquait le CRI `syncStatus: 'pending'` en local mais **retournait `true`** ; la page affichait un faux succès (branche `success` ignorait `errorMessage`). Aucun code ne relisait les CRI `pending` pour les repousser, et les listes lisaient uniquement le serveur.
- **Correctif** :
  - `services/sync_service.dart` (nouveau) : repousse les CRI `pending` non-brouillons au démarrage, au retour de connectivité (mobile) et avant chargement des listes.
  - Contrôleurs service/projet : message hors-ligne explicite ; pages formulaire : snackbar orange « enregistré sur l'appareil » au lieu du faux succès vert.
  - `personal_history_screen` + `global_history_screen` : fusion des CRI locaux `pending` (badge « Non synchronisé », dédup par id serveur).
- **Prévention** : jamais retourner « succès » à l'UI quand un push distant échoue silencieusement ; tout état `pending` local doit avoir un mécanisme de resynchronisation ET être visible dans l'UI.
