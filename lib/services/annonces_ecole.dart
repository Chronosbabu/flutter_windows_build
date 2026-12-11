import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app_state.dart';
import 'device_auth.dart';

// ============================================================================
// 📢 ANNONCES DE L'ADMINISTRATEUR EDUPAY
// ============================================================================
// L'administrateur publie une annonce depuis « EduPay Admin » (page
// Annonces) pour une, plusieurs ou toutes les écoles.
//
//   - L'application la récupère sur le serveur (/announcements/pending) au
//     démarrage, toutes les [intervalle] secondes et au retour au premier
//     plan, dès que l'ordinateur est en ligne.
//   - Elle s'affiche dans une boîte de dialogue AU-DESSUS DE TOUT,
//     impossible à fermer. Le bouton « J'ai lu et compris » ne s'active
//     qu'après [attenteLecture] : la personne doit la lire.
//   - L'annonce est gardée sur l'ordinateur : même redémarrée sans
//     internet, l'application la réaffiche tant qu'elle n'est pas confirmée.
//   - Chaque ordinateur confirme pour lui-même ; la confirmation est envoyée
//     au serveur (l'administrateur voit qui l'a lue et quand), et renvoyée
//     plus tard si l'ordinateur était hors ligne.
//   - Ce n'est pas une messagerie : l'école ne peut pas répondre.
// ============================================================================

class Annonce {
  final String id;
  final String titre;
  final String texte;
  final String? date;

  const Annonce(
      {required this.id, required this.titre, required this.texte, this.date});

  static Annonce? depuisJson(dynamic j) {
    if (j is! Map) return null;
    final id = (j['id'] ?? '').toString();
    if (id.isEmpty) return null;
    return Annonce(
      id: id,
      titre: (j['title'] ?? '').toString(),
      texte: (j['body'] ?? '').toString(),
      date: j['created_at']?.toString(),
    );
  }

  Map<String, dynamic> versJson() =>
      {'id': id, 'title': titre, 'body': texte, 'created_at': date};
}

class AnnoncesEcole extends ChangeNotifier with WidgetsBindingObserver {
  AnnoncesEcole._();

  static final AnnoncesEcole instance = AnnoncesEcole._();

  static const String _serveur = 'https://jsinf.onrender.com';
  static const String _cleAnnonces = 'annonces_admin_en_attente';
  static const String _cleLues = 'annonces_admin_lues';
  static const String _cleAEnvoyer = 'annonces_admin_confirmations';
  static const Duration intervalle = Duration(seconds: 15);
  static const Duration attenteLecture = Duration(seconds: 15);

  /// Désactivé seulement dans les tests (pas d'appel réseau).
  @visibleForTesting
  static bool verificationsAuto = true;

  /// Code de l'école actuellement connectée (fourni par [GardeAnnonces]).
  String? Function() codeEcole = () => null;

  /// Annonces connues par école (CODE → liste), gardées sur l'ordinateur.
  final Map<String, List<Annonce>> _parEcole = {};

  /// Annonces déjà confirmées sur cet ordinateur ("CODE|id").
  final Set<String> _lues = {};

  /// Confirmations pas encore reçues par le serveur ("CODE|id").
  final Set<String> _aEnvoyer = {};

  bool _demarre = false;
  bool _enCours = false;
  Timer? _minuteur;

  String? get _codeActuel {
    final c = codeEcole()?.trim().toUpperCase();
    return (c == null || c.isEmpty) ? null : c;
  }

  /// L'annonce à afficher maintenant (la plus ancienne non confirmée).
  Annonce? get annonceAAfficher {
    final code = _codeActuel;
    if (code == null) return null;
    for (final a in _parEcole[code] ?? const <Annonce>[]) {
      if (!_lues.contains('$code|${a.id}')) return a;
    }
    return null;
  }

  /// Nombre d'annonces non confirmées (pour « 1 sur 2 »).
  int get nombreEnAttente {
    final code = _codeActuel;
    if (code == null) return 0;
    return (_parEcole[code] ?? const <Annonce>[])
        .where((a) => !_lues.contains('$code|${a.id}'))
        .length;
  }

  /// Relit ce qui est gardé sur l'ordinateur (annonces, confirmations).
  Future<void> charger() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _parEcole.clear();
      _lues.clear();
      _aEnvoyer.clear();
      _lues.addAll(prefs.getStringList(_cleLues) ?? const []);
      _aEnvoyer.addAll(prefs.getStringList(_cleAEnvoyer) ?? const []);
      final brut = prefs.getString(_cleAnnonces);
      if (brut != null && brut.isNotEmpty) {
        final m = jsonDecode(brut);
        if (m is Map) {
          m.forEach((code, liste) {
            if (liste is List) {
              _parEcole[code.toString()] =
                  liste.map(Annonce.depuisJson).whereType<Annonce>().toList();
            }
          });
        }
      }
    } catch (_) {}
    notifyListeners();
  }

  Future<void> _enregistrer() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
          _cleAnnonces,
          jsonEncode(_parEcole.map((code, liste) =>
              MapEntry(code, liste.map((a) => a.versJson()).toList()))));
      await prefs.setStringList(_cleLues, _lues.toList());
      await prefs.setStringList(_cleAEnvoyer, _aEnvoyer.toList());
    } catch (_) {}
  }

  /// Lance les vérifications automatiques (une seule fois).
  void demarrer() {
    if (_demarre || !verificationsAuto) return;
    _demarre = true;
    WidgetsBinding.instance.addObserver(this);
    _minuteur = Timer.periodic(intervalle, (_) => verifier());
    charger().then((_) => verifier());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) verifier();
  }

  /// Demande les annonces au serveur. Sans internet : rien ne change, les
  /// annonces gardées sur l'ordinateur restent affichées.
  Future<void> verifier() async {
    final code = _codeActuel;
    if (code == null || _enCours) return;
    _enCours = true;
    try {
      await _envoyerConfirmations();
      final r = await http
          .get(Uri.parse('$_serveur/announcements/pending'
              '?school_code=${Uri.encodeQueryComponent(code)}'))
          .timeout(const Duration(seconds: 10));
      if (r.statusCode == 200) {
        final data = jsonDecode(utf8.decode(r.bodyBytes));
        if (data is Map && data['announcements'] is List) {
          await appliquer(
              code,
              (data['announcements'] as List)
                  .map(Annonce.depuisJson)
                  .whereType<Annonce>()
                  .toList());
        }
      }
    } catch (_) {
      // hors ligne ou serveur injoignable : on réessaiera.
    } finally {
      _enCours = false;
    }
  }

  /// Remplace les annonces connues de l'école [code] par celles du serveur
  /// (une annonce retirée par l'administrateur disparaît).
  Future<void> appliquer(String code, List<Annonce> annonces) async {
    final c = code.trim().toUpperCase();
    if (c.isEmpty) return;
    final avant = (_parEcole[c] ?? const <Annonce>[]).map((a) => a.id).join(',');
    final apres = annonces.map((a) => a.id).join(',');
    _parEcole[c] = annonces;
    if (avant != apres) {
      await _enregistrer();
      notifyListeners();
    }
  }

  /// « J'ai lu et compris » : l'annonce ne s'affiche plus sur cet
  /// ordinateur ; la confirmation part au serveur dès que possible.
  Future<void> confirmerLecture(Annonce a) async {
    final code = _codeActuel;
    if (code == null) return;
    final cle = '$code|${a.id}';
    _lues.add(cle);
    _aEnvoyer.add(cle);
    await _enregistrer();
    notifyListeners();
    unawaited(_envoyerConfirmations());
  }

  Future<void> _envoyerConfirmations() async {
    if (_aEnvoyer.isEmpty) return;
    final appareil = DeviceAuth.nomAppareil();
    bool change = false;
    for (final cle in _aEnvoyer.toList()) {
      final i = cle.indexOf('|');
      if (i <= 0) {
        _aEnvoyer.remove(cle);
        change = true;
        continue;
      }
      try {
        final r = await http
            .post(Uri.parse('$_serveur/announcements/ack'),
                headers: {'Content-Type': 'application/json'},
                body: jsonEncode({
                  'school_code': cle.substring(0, i),
                  'id': cle.substring(i + 1),
                  'device': appareil,
                }))
            .timeout(const Duration(seconds: 10));
        // 404 : annonce retirée entre-temps, inutile de réessayer.
        if (r.statusCode == 200 || r.statusCode == 404) {
          _aEnvoyer.remove(cle);
          change = true;
        }
      } catch (_) {
        break; // hors ligne : on réessaiera à la prochaine vérification.
      }
    }
    if (change) await _enregistrer();
  }

  @override
  void dispose() {
    _minuteur?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
}

/// Enveloppe toute l'application : s'il y a une annonce non confirmée pour
/// l'école connectée, elle s'affiche par-dessus tout, et rien d'autre ne
/// peut être touché tant qu'elle n'est pas confirmée.
class GardeAnnonces extends StatefulWidget {
  const GardeAnnonces({super.key, required this.child});
  final Widget child;

  @override
  State<GardeAnnonces> createState() => _GardeAnnoncesState();
}

class _GardeAnnoncesState extends State<GardeAnnonces> {
  final AnnoncesEcole _service = AnnoncesEcole.instance;
  AppState? _appState;
  String? _dernierCode;

  @override
  void initState() {
    super.initState();
    _service.demarrer();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final appState = Provider.of<AppState>(context);
    _appState = appState;
    _service.codeEcole = () => _appState?.schoolCode;
    final code = appState.schoolCode;
    if (code != _dernierCode) {
      _dernierCode = code;
      if (code != null && code.isNotEmpty) _service.verifier();
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _service,
      builder: (context, child) {
        final annonce = _service.annonceAAfficher;
        final bloque = annonce != null;
        if (bloque) FocusManager.instance.primaryFocus?.unfocus();
        return Stack(fit: StackFit.expand, children: [
          ExcludeFocus(
            excluding: bloque,
            child: IgnorePointer(ignoring: bloque, child: child!),
          ),
          if (annonce != null)
            BoiteAnnonce(
              key: ValueKey(annonce.id),
              annonce: annonce,
              restantes: _service.nombreEnAttente,
              onLu: () => _service.confirmerLecture(annonce),
            ),
        ]);
      },
      child: widget.child,
    );
  }
}

/// La boîte de dialogue de l'annonce (impossible à fermer).
class BoiteAnnonce extends StatefulWidget {
  const BoiteAnnonce({
    super.key,
    required this.annonce,
    required this.restantes,
    required this.onLu,
  });

  final Annonce annonce;
  final int restantes;
  final VoidCallback onLu;

  @override
  State<BoiteAnnonce> createState() => _BoiteAnnonceState();
}

class _BoiteAnnonceState extends State<BoiteAnnonce> {
  late int _secondes = AnnoncesEcole.attenteLecture.inSeconds;
  Timer? _compte;

  @override
  void initState() {
    super.initState();
    _compte = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return;
      setState(() => _secondes--);
      if (_secondes <= 0) t.cancel();
    });
  }

  @override
  void dispose() {
    _compte?.cancel();
    super.dispose();
  }

  String _date(String? iso) {
    if (iso == null || iso.length < 16) return '';
    final j = iso.substring(8, 10), m = iso.substring(5, 7);
    final a = iso.substring(0, 4), h = iso.substring(11, 16);
    return 'Publiée le $j/$m/$a à $h';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final rouge = Colors.red.shade700;
    final pret = _secondes <= 0;
    final date = _date(widget.annonce.date);
    return Material(
      color: Colors.black.withValues(alpha: 0.72),
      child: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 680),
              child: Material(
                color: cs.surface,
                elevation: 24,
                borderRadius: BorderRadius.circular(18),
                clipBehavior: Clip.antiAlias,
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  // Bandeau rouge
                  Container(
                    width: double.infinity,
                    color: rouge,
                    padding:
                        const EdgeInsets.symmetric(horizontal: 22, vertical: 18),
                    child: Row(children: [
                      const Icon(Icons.campaign, color: Colors.white, size: 38),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'ANNONCE TRÈS IMPORTANTE',
                                style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 22,
                                    fontWeight: FontWeight.w900,
                                    letterSpacing: 0.5),
                              ),
                              Text(
                                widget.restantes > 1
                                    ? 'À ne pas ignorer · ${widget.restantes} annonces à lire'
                                    : 'À ne pas ignorer · lisez attentivement',
                                style: const TextStyle(
                                    color: Colors.white, fontSize: 14),
                              ),
                            ]),
                      ),
                    ]),
                  ),
                  // Texte de l'annonce
                  Flexible(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(26, 22, 26, 8),
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (widget.annonce.titre.isNotEmpty)
                              Text(widget.annonce.titre,
                                  style: theme.textTheme.titleLarge?.copyWith(
                                      fontWeight: FontWeight.bold,
                                      color: rouge)),
                            if (date.isNotEmpty) ...[
                              const SizedBox(height: 4),
                              Text(date,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                      color: cs.onSurfaceVariant)),
                            ],
                            const SizedBox(height: 16),
                            Text(
                              widget.annonce.texte,
                              style: theme.textTheme.bodyLarge
                                  ?.copyWith(height: 1.5, fontSize: 17),
                            ),
                          ]),
                    ),
                  ),
                  const Divider(height: 1),
                  Padding(
                    padding: const EdgeInsets.all(18),
                    child: Row(children: [
                      Expanded(
                        child: Text(
                          pret
                              ? 'Confirmez que vous avez lu cette annonce.'
                              : 'Veuillez lire l\'annonce… ($_secondes s)',
                          style: theme.textTheme.bodyMedium
                              ?.copyWith(color: cs.onSurfaceVariant),
                        ),
                      ),
                      const SizedBox(width: 12),
                      FilledButton.icon(
                        style: FilledButton.styleFrom(
                          backgroundColor: rouge,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 22, vertical: 18),
                        ),
                        onPressed: pret ? widget.onLu : null,
                        icon: const Icon(Icons.check),
                        label: Text(pret
                            ? "J'ai lu et compris"
                            : "J'ai lu et compris ($_secondes)"),
                      ),
                    ]),
                  ),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
