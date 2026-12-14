import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../frais_scolaires.dart';
import '../app_state.dart';
import '../services/epson_printer_service.dart';
import '../services/parent_sync_service.dart';
import 'enregistrer_eleve_screen.dart';
import 'paiement_eleve_screen.dart';
import 'repartition_screen.dart';
import 'settings_screen.dart';
import 'student_list_screen.dart';
import 'admin_dashboard_screen.dart';
import 'recus_screen.dart';
import 'liste_ordre_screen.dart';
// ⚡ NOUVEAU — Module Discipline
import 'discipline_registre_screen.dart';
// ⚡ NOUVEAU — Autres Frais de Paiement (éphémères)
import 'autres_frais_screen.dart';
// ⚡ NOUVEAU — Écran dédié à la génération de rapport PDF (remplace
// l'ancienne boîte de dialogue) : filtres + gestion des signataires.
import 'report_generation_screen.dart';
// ⚡ NOUVEAU — Messagerie école ⇄ parents (confirmation de lecture +
// réception des messages des parents)
import 'messagerie_screen.dart';
// ⚡ NOUVEAU — Mise en forme des reçus (formats par défaut + personnalisé)
import 'receipt_layout_screen.dart';
// ⚡ NOUVEAU — Retenues sur paiements (avant répartition par pourcentages)
import 'retenues_screen.dart';
import 'enfants_agents_screen.dart';
// 📝 Examens envoyés par les enseignants (application EduPay Enseignant)
import 'examens_screen.dart';
import '../services/examens/examens_api.dart';
import 'sync_protection.dart';
// ⚡ NOUVEAU — notifications en haut à droite (toutes les pages)
import '../services/notifications_ecole.dart';

class SchoolHomeScreen extends StatefulWidget {
  const SchoolHomeScreen({super.key});

  @override
  State<SchoolHomeScreen> createState() => _SchoolHomeScreenState();
}

class _SchoolHomeScreenState extends State<SchoolHomeScreen> {
  late FraisScolaires fraisScolaires;

  // ⚡ évite de ré-écraser schoolCode à chaque frame/build tant que le
  // chargement initial n'est pas terminé.
  bool _initialLoadDone = false;
  // 🔐 mise de côté des données d'une autre école en cours (voir build)
  bool _miseDeCoteEnCours = false;

  // ⚡ NOUVEAU — état du bouton SOS de sauvegarde rapide
  bool _sosBackupEnCours = false;

  // ⚡ NOUVEAU — nombre de messages de parents non lus (pastille rouge)
  int _parentUnread = 0;
  // 📝 examens reçus des enseignants, pas encore ouverts (pastille rouge)
  int _examensNouveaux = 0;
  bool _refreshingUnread = false;
  Timer? _unreadTimer;

  // ⚡ NOUVEAU — surveillance des événements -> notifications
  SurveillanceNotifications? _surveillance;

  @override
  void initState() {
    super.initState();
    fraisScolaires = FraisScolaires();
    _installerResolveurInfosEleve();
    _loadData();
    // Actualisation automatique de la pastille « messages des parents ».
    _unreadTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (!mounted || !_initialLoadDone) return;
      _refreshParentUnread();
    });
  }

  @override
  void dispose() {
    _unreadTimer?.cancel();
    _surveillance?.arreter();
    CentreNotifications.instance.desactiver();
    super.dispose();
  }

  // ============================================================
  // ⚡ NOUVEAU — NOTIFICATIONS : ouverture de la page concernée
  // ============================================================
  void _ouvrirDepuisNotification(NotificationEcole n) {
    final nav = navigateurPrincipal.currentState;
    if (nav == null) return;
    Widget? page;
    switch (n.type) {
      case TypeNotification.messagesParents:
        page = MessagerieScreen(fraisScolaires: fraisScolaires);
        break;
      case TypeNotification.mobileMoney:
      case TypeNotification.promoteur:
        page = PaiementEleveScreen(fraisScolaires: fraisScolaires);
        break;
      case TypeNotification.abonnement:
        page = SettingsScreen(fraisScolaires: fraisScolaires);
        break;
      case TypeNotification.rappelPaiements:
        page = ListeOrdreScreen(fraisScolaires: fraisScolaires);
        break;
    }
    if (page == null) return;
    final Widget cible = page;
    nav.push(MaterialPageRoute(builder: (_) => cible)).then((_) {
      if (mounted) {
        setState(() {});
        _refreshParentUnread();
      }
    });
  }

  Future<void> _demarrerNotifications() async {
    final code = fraisScolaires.schoolCode;
    if (code == null || code.isEmpty) return;
    await CentreNotifications.instance.activer(
      ecole: code,
      ouvrir: _ouvrirDepuisNotification,
    );
    _surveillance ??= SurveillanceNotifications(fraisScolaires);
    _surveillance!.demarrer();
  }

  // ============================================================
  // ⚡ NOUVEAU — INFORMATIONS DE L'ÉLÈVE POUR LES REÇUS
  // (adresse, père, mère, date de naissance, champs personnalisés).
  // Utilisé uniquement pour la mise en page : ne touche pas à
  // la communication avec l'imprimante.
  // ============================================================
  String _normaliserNom(String s) =>
      s.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

  String _formaterDate(String brut) {
    final v = brut.trim();
    if (RegExp(r'^\d{4}-\d{2}-\d{2}').hasMatch(v)) {
      final p = v.substring(0, 10).split('-');
      return '${p[2]}/${p[1]}/${p[0]}';
    }
    return v;
  }

  void _installerResolveurInfosEleve() {
    EscPosPrinterService.studentInfoResolver =
        (String studentId, String studentName) {
      final Map<String, String> out = <String, String>{};
      try {
        dynamic eleve;
        if (studentId.isNotEmpty) {
          eleve = fraisScolaires.trouverEleveParId(studentId);
        }
        if (eleve == null) {
          final cible = _normaliserNom(studentName);
          for (final e in fraisScolaires.currentData.eleves) {
            if (_normaliserNom('${e.nom} ${e.postNom} ${e.prenom}') == cible) {
              eleve = e;
              break;
            }
          }
        }
        if (eleve == null) return out;

        String lire(dynamic Function() f) {
          try {
            final v = f();
            return v == null ? '' : v.toString().trim();
          } catch (_) {
            return '';
          }
        }

        out['adresse'] = lire(() => eleve.adresse);
        out['pere'] = lire(() => eleve.pereNom);
        out['mere'] = lire(() => eleve.mereNom);
        out['dateNaissance'] = _formaterDate(lire(() => eleve.dateNaissance));
        try {
          final cf = eleve.customFields;
          if (cf is Map) {
            cf.forEach((k, v) {
              out['cf:$k'] = v == null ? '' : v.toString().trim();
            });
          }
        } catch (_) {}
      } catch (_) {}
      return out;
    };
  }

  Future<void> _loadData() async {
    final appState = Provider.of<AppState>(context, listen: false);

    await fraisScolaires.loadData();

    final localCode = fraisScolaires.schoolCode;
    final stateCode = appState.schoolCode;

    if (stateCode != null && stateCode.isNotEmpty) {
      if (localCode != stateCode) {
        // 🔐 Les données de cet ordinateur sont celles d'une AUTRE école
        // (déconnexion forcée puis activation / connexion d'une autre
        // école) : on les met de côté au lieu de les renommer, sinon elles
        // seraient envoyées au serveur sous le code de cette école.
        if (localCode != null &&
            localCode.trim().isNotEmpty &&
            localCode.trim().toUpperCase() !=
                stateCode.trim().toUpperCase()) {
          await fraisScolaires.mettreDeCoteDonneesAutreEcole(stateCode);
        }
        fraisScolaires.schoolCode = stateCode;
        await fraisScolaires.saveData();
      }
    } else if (localCode != null && localCode.isNotEmpty) {
      await appState.setSchoolCode(localCode);
    }

    _initialLoadDone = true;
    if (mounted) setState(() {});
    // 💸 Paiements → parents en temps réel (minerval ET autres frais), quelle
    // que soit la page ouverte (avant : seulement après avoir ouvert la page
    // des paiements).
    unawaited(ParentSyncService.instance
        .attach(fraisScolaires, password: appState.backupPassword));
    _refreshParentUnread();
    // ⚡ NOUVEAU — notifications (après le chargement des données)
    _demarrerNotifications();
  }

  // ⚡ NOUVEAU — interroge le serveur pour la pastille rouge.
  /// 📝 Nombre d'examens reçus des enseignants et pas encore ouverts.
  Future<void> _refreshExamensNouveaux() async {
    final code = fraisScolaires.schoolCode;
    if (code == null || code.isEmpty) return;
    try {
      final liste = await ExamensApi(code).examens();
      final n = liste.where((e) => e['statut'] == 'nouveau').length;
      if (mounted && n != _examensNouveaux) {
        setState(() => _examensNouveaux = n);
      }
    } catch (_) {
      // hors-ligne ou serveur pas encore à jour : on garde la valeur
    }
  }

  Future<void> _refreshParentUnread() async {
    _refreshExamensNouveaux();
    if (_refreshingUnread) return;
    final code = fraisScolaires.schoolCode;
    if (code == null || code.isEmpty) return;
    _refreshingUnread = true;
    try {
      // ⚡ Même calcul que getParentUnreadTotal, mais on sait si le serveur a
      // répondu : hors-ligne, on garde la dernière valeur (sinon la pastille
      // retombait à 0 et les mêmes messages revenaient comme « nouveaux »).
      final r = await fraisScolaires.getParentConversations();
      if (r['success'] != true) return;
      final n = (r['total_unread'] as num?)?.toInt() ?? 0;
      if (mounted && n != _parentUnread) {
        setState(() => _parentUnread = n);
      }
      // ⚡ NOUVEAU — nouveau message de parent -> notification
      if (mounted) await _surveillance?.signalerMessagesParents(n);
    } catch (_) {
      // hors-ligne : on garde la dernière valeur
    } finally {
      _refreshingUnread = false;
    }
  }

  // ⚡ NOUVEAU — ouvre un écran puis rafraîchit la pastille au retour.
  Future<void> _openAndRefresh(Widget screen) async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => screen),
    );
    if (mounted) _refreshParentUnread();
  }

  // ============================================================
  // ⚡ NOUVEAU — BOUTON SOS : SAUVEGARDE RAPIDE SUR LE SERVEUR
  // ============================================================
  Future<void> _confirmerSosBackup() async {
    final appState = Provider.of<AppState>(context, listen: false);

    // Si le code école ou le mot de passe de sauvegarde ne sont pas
    // encore configurés, impossible de sauvegarder — on prévient
    // l'utilisateur au lieu de planter silencieusement.
    if (appState.schoolCode == null ||
        appState.schoolCode!.isEmpty ||
        appState.backupPassword == null ||
        appState.backupPassword!.isEmpty) {
      await showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Row(
            children: [
              Icon(Icons.warning_amber_rounded, color: Colors.orange, size: 28),
              SizedBox(width: 8),
              Text("Configuration requise"),
            ],
          ),
          content: const Text(
            "Pour utiliser la sauvegarde rapide, vous devez d'abord "
                "définir un Code École et un Mot de Passe de Sauvegarde "
                "dans les Paramètres (une seule fois).",
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text("Fermer"),
            ),
            ElevatedButton(
              onPressed: () {
                Navigator.pop(ctx);
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) =>
                        SettingsScreen(fraisScolaires: fraisScolaires),
                  ),
                );
              },
              child: const Text("Aller aux Paramètres"),
            ),
          ],
        ),
      );
      return;
    }

    // Boîte de dialogue d'alerte de confirmation rapide
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.cloud_upload, color: Colors.red, size: 28),
            SizedBox(width: 8),
            Text("Sauvegarde Rapide"),
          ],
        ),
        content: const Text(
          "Voulez-vous sauvegarder immédiatement toutes les données "
              "sur le serveur ?\n\n"
              "Cela mettra à jour le résumé du promoteur et permettra "
              "aux parents de retrouver leurs enfants.",
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text("Annuler"),
          ),
          ElevatedButton.icon(
            icon: const Icon(Icons.cloud_upload),
            label: const Text("Sauvegarder Maintenant"),
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.red,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, true),
          ),
        ],
      ),
    );

    if (confirm != true) return;

    setState(() => _sosBackupEnCours = true);

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text("⏳ Sauvegarde en cours..."),
          duration: Duration(seconds: 2),
        ),
      );
    }

    final result = await fraisScolaires.backupToServer(
      appState.schoolCode!,
      appState.backupPassword!,
    );

    if (!mounted) return;

    setState(() => _sosBackupEnCours = false);

    // ⚡ ÉTAPE 5 — chiffres anormaux après la récupération automatique : rien
    // n'a été envoyé ; l'utilisateur garde ou annule.
    if (result['code'] == 'ANOMALIE_FUSION' ||
        result['autreOrdinateur'] == true) {
      await afficherResumeSync(context, fraisScolaires, result);
      if (!mounted) return;
    }

    final bool success = result['success'] == true;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(success
            ? "✅ Sauvegarde réussie ! Données à jour sur le serveur."
            : "❌ Échec de la sauvegarde : ${result['error'] ?? 'erreur inconnue'}"),
        backgroundColor: success ? Colors.green : Colors.red,
        duration: Duration(seconds: success ? 3 : 6),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final appState = Provider.of<AppState>(context);
    // Mode « Communication seulement » : paiements et frais masqués.
    final comm = appState.communicationSeulement;

    if (_initialLoadDone &&
        appState.schoolCode != null &&
        appState.schoolCode!.isNotEmpty &&
        fraisScolaires.schoolCode != appState.schoolCode) {
      final local = (fraisScolaires.schoolCode ?? '').trim().toUpperCase();
      final cible = appState.schoolCode!.trim().toUpperCase();
      if (local.isNotEmpty && local != cible) {
        // 🔐 Le code a changé pendant que l'application était ouverte : les
        // données chargées sont celles d'une AUTRE école. On les met de
        // côté au lieu de les renommer (sinon elles partiraient au serveur
        // sous le code de la nouvelle école).
        if (!_miseDeCoteEnCours) {
          _miseDeCoteEnCours = true;
          final code = appState.schoolCode!;
          Future(() async {
            try {
              await fraisScolaires.mettreDeCoteDonneesAutreEcole(code);
              await fraisScolaires.saveData();
            } finally {
              _miseDeCoteEnCours = false;
              if (mounted) setState(() {});
            }
          });
        }
      } else {
        fraisScolaires.schoolCode = appState.schoolCode;
        fraisScolaires.saveData();
      }
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(
          "${appState.schoolName} - ${fraisScolaires.currentYear}",
        ),
        centerTitle: true,
        actions: [
          // ⚡ NOUVEAU — bouton SOS également accessible depuis l'AppBar
          IconButton(
            icon: _sosBackupEnCours
                ? const SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: Colors.white,
              ),
            )
                : const Icon(Icons.cloud_upload),
            tooltip: "Sauvegarde Rapide (SOS)",
            onPressed: _sosBackupEnCours ? null : _confirmerSosBackup,
          ),
          IconButton(
            icon: const Icon(Icons.settings),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) =>
                    SettingsScreen(fraisScolaires: fraisScolaires),
              ),
            ),
          ),
        ],
      ),
      // ⚡ NOUVEAU — Bouton SOS flottant, très visible, en forme d'alerte
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _sosBackupEnCours ? null : _confirmerSosBackup,
        backgroundColor: Colors.red,
        foregroundColor: Colors.white,
        icon: _sosBackupEnCours
            ? const SizedBox(
          width: 20,
          height: 20,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            color: Colors.white,
          ),
        )
            : const Icon(Icons.sos),
        label: Text(_sosBackupEnCours ? "Sauvegarde..." : "SOS Sauvegarde"),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            // ==================== BANDEAU SOS D'ALERTE ====================
            Container(
              margin: const EdgeInsets.only(bottom: 16),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Colors.red.shade50,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.red.shade300, width: 1.2),
              ),
              child: Row(
                children: [
                  Icon(Icons.warning_amber_rounded,
                      color: Colors.red.shade700, size: 28),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Text(
                      "Besoin de sauvegarder rapidement ? Utilisez le "
                          "bouton SOS ci-dessous ou en haut à droite — "
                          "pas besoin d'aller dans les Paramètres.",
                      style: TextStyle(fontSize: 12.5, color: Colors.black87),
                    ),
                  ),
                  const SizedBox(width: 8),
                  ElevatedButton.icon(
                    icon: _sosBackupEnCours
                        ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                        : const Icon(Icons.sos, size: 18),
                    label: const Text("SOS"),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.red,
                      foregroundColor: Colors.white,
                    ),
                    onPressed: _sosBackupEnCours ? null : _confirmerSosBackup,
                  ),
                ],
              ),
            ),

            // ==================== CARTE RÉSUMÉ ====================
            Card(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  children: [
                    Text(
                      'Année : ${fraisScolaires.currentYear}',
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Élèves : ${fraisScolaires.currentData.eleves.where((e) => !e.sorti).length}',
                    ),
                    if (!comm)
                      Text(
                        'Total Collecté : '
                            '${fraisScolaires.getYearTotalCollected().toStringAsFixed(0)} FC',
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 20),

            // ==================== GRILLE DES BOUTONS ====================
            GridView.count(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              crossAxisCount: 2,
              mainAxisSpacing: 16,
              crossAxisSpacing: 16,
              childAspectRatio: 1.1,
              children: [
                _buildCard(
                  Icons.person_add,
                  "Ajouter Élève",
                      () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => EnregistrerEleveScreen(
                          fraisScolaires: fraisScolaires),
                    ),
                  ),
                ),
                if (!comm)
                _buildCard(
                  Icons.payment,
                  "Paiements",
                      () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => PaiementEleveScreen(
                          fraisScolaires: fraisScolaires),
                    ),
                  ),
                ),
                // ⚡ NOUVEAU — Autres Frais de Paiement (éphémères, ex:
                // Frais de l'État, Frais d'Aide...).
                if (!comm)
                _buildCard(
                  Icons.request_page,
                  "Autres Frais",
                      () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => AutresFraisScreen(
                          fraisScolaires: fraisScolaires),
                    ),
                  ),
                ),
                _buildCard(
                  Icons.list_alt,
                  "Registre des Élèves",
                      () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => StudentListScreen(
                          fraisScolaires: fraisScolaires),
                    ),
                  ),
                ),
                // ⚡ CORRIGÉ — ouvre désormais une vraie page dédiée
                // (ReportGenerationScreen) au lieu d'une boîte de
                // dialogue, avec gestion des signataires du rapport.
                if (!comm)
                _buildCard(
                  Icons.picture_as_pdf,
                  "Rapport PDF",
                      () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => ReportGenerationScreen(
                          fraisScolaires: fraisScolaires),
                    ),
                  ),
                ),
                if (!comm)
                _buildCard(
                  Icons.share,
                  "Répartition",
                      () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => RepartitionScreen(
                          fraisScolaires: fraisScolaires),
                    ),
                  ),
                ),
                _buildCard(
                  Icons.admin_panel_settings,
                  "Admin Dashboard",
                      () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => AdminDashboardScreen(
                          fraisScolaires: fraisScolaires),
                    ),
                  ),
                ),
                if (!comm)
                _buildCard(
                  Icons.receipt_long,
                  "Historique Reçus",
                      () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) =>
                          RecusScreen(fraisScolaires: fraisScolaires),
                    ),
                  ),
                ),
                // ⚡ NOUVEAU — choix du format des reçus (grand format,
                // classique compact ou personnalisé) + infos de l'élève.
                if (!comm)
                _buildCard(
                  Icons.tune,
                  "Mise en forme reçus",
                      () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => ReceiptLayoutScreen(
                          fraisScolaires: fraisScolaires),
                    ),
                  ),
                ),
                // ⚡ Enfants des agents : argent déposé à l'administration,
                // hors caisse, avec leurs propres listes et rapports.
                if (!comm)
                _buildCard(
                  Icons.badge,
                  "Enfants des agents",
                      () => _openAndRefresh(
                    EnfantsAgentsScreen(fraisScolaires: fraisScolaires),
                  ),
                ),
                if (!comm)
                _buildCard(
                  Icons.fact_check,
                  "Liste En Ordre",
                      () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) =>
                          ListeOrdreScreen(fraisScolaires: fraisScolaires),
                    ),
                  ),
                ),
                // ⚡ NOUVEAU — retenues personnalisables sur chaque paiement,
                // prélevées avant le calcul des pourcentages.
                if (!comm)
                _buildCard(
                  Icons.content_cut,
                  "Retenues",
                      () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) =>
                          RetenuesScreen(fraisScolaires: fraisScolaires),
                    ),
                  ),
                ),
                // ⚡ NOUVEAU — Module Discipline : registre d'absences,
                // convocations individuelles et communiqués aux parents.
                _buildCard(
                  Icons.rule_folder,
                  "Discipline",
                      () => _openAndRefresh(
                    DisciplineRegistreScreen(fraisScolaires: fraisScolaires),
                  ),
                ),
                // ⚡ Messagerie des parents : UNE seule tuile (écrire,
                // messages reçus, qui a lu), pastille rouge = non lus.
                _buildCard(
                  Icons.forum,
                  "Messagerie parents",
                      () => _openAndRefresh(
                    MessagerieScreen(fraisScolaires: fraisScolaires),
                  ),
                  badge: _parentUnread,
                ),
                // 📝 Examens : reçus des enseignants (impression / PDF) et
                // gestion des comptes enseignants.
                _buildCard(
                  Icons.history_edu,
                  "Examens",
                      () => _openAndRefresh(
                    ExamensScreen(fraisScolaires: fraisScolaires),
                  ),
                  badge: _examensNouveaux,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCard(IconData icon, String label, VoidCallback onTap,
      {int badge = 0}) {
    return GestureDetector(
      onTap: onTap,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            child: Card(
              elevation: 6,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, size: 50, color: Colors.indigo),
                  const SizedBox(height: 12),
                  Text(
                    label,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 16,
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (badge > 0)
            Positioned(
              top: 6,
              right: 6,
              child: Container(
                constraints:
                const BoxConstraints(minWidth: 26, minHeight: 26),
                padding: const EdgeInsets.symmetric(horizontal: 7),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: const Color(0xFFC62828),
                  borderRadius: BorderRadius.circular(13),
                  border: Border.all(color: Colors.white, width: 2),
                ),
                child: Text(
                  badge > 99 ? '99+' : '$badge',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}