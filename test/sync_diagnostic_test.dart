// ============================================================================
// DIAGNOSTIC DE SYNCHRONISATION — reproduction des symptômes
// ----------------------------------------------------------------------------
// Aucun appel réseau réel : les requêtes HTTP de l'application sont
// interceptées (runWithClient) par un FAUX SERVEUR en mémoire qui reproduit
// la logique de /Users/mac/Desktop/jsinf/app.py (/backup, /restore) et de
// payment_sync.py (/school/sync_student_payments).
// Chaque « appareil » a son propre dossier temporaire : son fichier local
// (school_fees_data.json) y est écrit et relu comme dans l'application.
// Aucun fichier de vraies données n'est lu ni écrit.
// ============================================================================
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:c_schollapp/frais_scolaires.dart';
import 'package:c_schollapp/models.dart';
import 'package:c_schollapp/services/doublons_eleves.dart';

// ---------------------------------------------------------------------------
// FAUX SERVEUR (logique copiée de app.py / payment_sync.py)
// ---------------------------------------------------------------------------
class FauxServeur {
  final Map<String, Map<String, dynamic>> ecoles = {};
  // IDs d'élèves utilisés par d'AUTRES écoles (_get_all_ids_except).
  final Set<String> idsAutresEcoles = {};
  int nbBackups = 0;

  static dynamic _copie(dynamic v) => json.decode(json.encode(v));

  int _rev(Map<String, dynamic>? d) =>
      (d?['_revision'] as num?)?.toInt() ?? 0;

  Map<String, num> _stats(Map<String, dynamic>? d) {
    int eleves = 0, tx = 0;
    double paye = 0;
    final h = (d?['history'] as Map?) ?? {};
    for (final y in h.values) {
      for (final e in ((y as Map)['eleves'] as List? ?? [])) {
        eleves++;
        tx += ((e as Map)['transactions'] as List? ?? []).length;
        ((e['paid'] as Map?) ?? {})
            .forEach((k, v) => paye += (v as num).toDouble());
      }
    }
    return {'eleves': eleves, 'tx': tx, 'paye': paye};
  }

  http.Response _json(int code, Object body) =>
      http.Response(json.encode(body), code,
          headers: {'content-type': 'application/json; charset=utf-8'});

  Future<http.Response> gerer(http.Request req) async {
    final path = req.url.path;
    if (path == '/backup' && req.method == 'POST') return _backup(req);
    if (path == '/restore' && req.method == 'GET') return _restore(req);
    if (path == '/school/sync_student_payments') return _syncPaiements(req);
    if (path == '/school/push_promoter_summary') return _json(200, {});
    if (path == '/verify_password') return _verifier(req);
    return _json(404, {'error': 'route inconnue en test : $path'});
  }

  http.Response _backup(http.Request req) {
    final body = json.decode(req.body) as Map<String, dynamic>;
    final code = (body['school_code'] as String).toLowerCase();
    final data = _copie(body['data']) as Map<String, dynamic>;
    final force = body['force'] == true;
    final base = body['base_revision'];
    final existing = ecoles[code];
    final serverRev = _rev(existing);
    // app.py : mot de passe stocké = celui envoyé, OU current_password.
    final stocke = existing?['backup_password'];
    if (stocke != null &&
        data['backup_password'] != stocke &&
        body['current_password'] != stocke) {
      return _json(401, {'error': 'Mot de passe incorrect'});
    }
    if (existing != null && !force) {
      if (base != null && (base as num).toInt() != serverRev) {
        return _json(409, {
          'error': 'version plus récente sur le serveur',
          'code': 'STALE_REVISION',
          'server_revision': serverRev,
        });
      }
      final o = _stats(existing), n = _stats(data);
      final problems = <String>[];
      if (o['eleves']! > 0 && n['eleves'] == 0) problems.add('aucun élève');
      if (o['eleves']! >= 5 && n['eleves']! < o['eleves']! * 0.7) {
        problems.add('élèves');
      }
      if (o['paye']! > 0 && n['paye']! < o['paye']! * 0.7) {
        problems.add('argent');
      }
      if (problems.isNotEmpty) {
        return _json(409, {
          'error': 'Sauvegarde refusée : ${problems.join(", ")}',
          'code': 'DATA_LOSS_GUARD',
        });
      }
    }
    // _resolve_id_conflicts : renomme les IDs déjà pris par une autre école.
    final corrections = <String, String>{};
    final own = <String>{};
    for (final y in (data['history'] as Map).values) {
      for (final e in ((y as Map)['eleves'] as List)) {
        own.add((e as Map)['id'] as String);
      }
    }
    final used = {...idsAutresEcoles, ...own};
    for (final y in (data['history'] as Map).values) {
      for (final e in ((y as Map)['eleves'] as List)) {
        final m = e as Map;
        final old = m['id'] as String;
        if (!idsAutresEcoles.contains(old)) continue;
        if (corrections.containsKey(old)) {
          m['id'] = corrections[old];
          continue;
        }
        final match = RegExp(r'^(.*?)(\d+)$').firstMatch(old);
        final basePrefix = match != null ? match.group(1)! : '${old}_';
        var c = 1;
        var nouveau = '$basePrefix$c';
        while (used.contains(nouveau)) {
          c++;
          nouveau = '$basePrefix$c';
        }
        corrections[old] = nouveau;
        m['id'] = nouveau;
        used.add(nouveau);
      }
    }
    if (corrections.isNotEmpty) {
      for (final l in ((data['autresFraisPaiementsByYear'] as Map?) ?? {})
          .values) {
        for (final p in (l as List)) {
          final m = p as Map;
          if (corrections.containsKey(m['eleveId'])) {
            m['eleveId'] = corrections[m['eleveId']];
          }
        }
      }
    }
    data['_revision'] = serverRev + 1;
    ecoles[code] = data;
    nbBackups++;
    return _json(200, {
      'message': 'Sauvegarde réussie',
      'corrections': corrections,
      'summary_saved': true,
      'revision': serverRev + 1,
    });
  }

  http.Response _restore(http.Request req) {
    final code = (req.url.queryParameters['school_code'] ?? '').toLowerCase();
    final d = ecoles[code];
    if (d == null) return _json(404, {'error': 'Aucune sauvegarde trouvée'});
    final donne = req.headers['X-Backup-Password'] ??
        req.headers['x-backup-password'];
    if (d['backup_password'] != null && donne != d['backup_password']) {
      return _json(401, {'error': 'Mot de passe incorrect'});
    }
    final out = _copie(d) as Map<String, dynamic>;
    out.remove('backup_password');
    out['revision'] = _rev(d);
    return _json(200, out);
  }

  http.Response _verifier(http.Request req) {
    final body = json.decode(req.body) as Map<String, dynamic>;
    final d = ecoles[(body['school_code'] as String).toLowerCase()];
    if (d == null) return _json(404, {'error': 'Aucune sauvegarde trouvée'});
    if (d['backup_password'] == body['password']) {
      return _json(200, {'valid': true});
    }
    return _json(401, {'valid': false, 'error': 'Mot de passe incorrect'});
  }

  // true = route corrigée (étape 2) ; false = ancienne route.
  bool routeCorrigee = true;

  http.Response _syncPaiements(http.Request req) =>
      routeCorrigee ? _syncPaiementsCorrige(req) : _syncPaiementsAncien(req);

  // payment_sync.py CORRIGÉ : mot de passe obligatoire, ajoute seulement les
  // transactions inconnues (jamais de suppression), ne crée aucun élève,
  // révision +1. Répond toujours 200 + done (compatibilité).
  http.Response _syncPaiementsCorrige(http.Request req) {
    final body = json.decode(req.body) as Map<String, dynamic>;
    final code = (body['school_code'] as String).toLowerCase();
    final recus = [
      for (final s in (body['students'] as List)) (s as Map)['id'].toString()
    ];
    final saved = ecoles[code];
    final pw = saved?['backup_password'];
    if (saved == null || pw == null || body['password'] != pw) {
      return _json(200, {
        'done': recus,
        'changed': 0,
        'ignored': recus,
        'auth_refused': saved != null,
      });
    }
    final year = (body['annee'] ?? saved['currentYear']).toString();
    final eleves =
        ((saved['history'] as Map?)?[year] as Map?)?['eleves'] as List? ?? [];
    String cle(Map t) {
      final id = (t['id'] ?? '').toString();
      return id.isNotEmpty && !id.startsWith('LEG_')
          ? id
          : 'SIG|${t['date']}|${t['mois']}|${(t['amount'] as num).toStringAsFixed(2)}';
    }

    int changes = 0;
    for (final snap in (body['students'] as List)) {
      final s = snap as Map;
      final sid = s['id'].toString();
      Map? e;
      for (final x in eleves) {
        if ((x as Map)['id'].toString().toUpperCase() == sid.toUpperCase()) {
          e = x;
        }
      }
      if (e == null) continue; // jamais de création
      final txs = (e['transactions'] as List);
      final connues = {for (final t in txs) cle(t as Map)};
      var ajout = false;
      for (final t in (s['transactions'] as List)) {
        if (connues.add(cle(t as Map))) {
          txs.add(_copie(t));
          ajout = true;
        }
      }
      if (!ajout) continue;
      final paid = <String, dynamic>{};
      for (final t in txs) {
        final m = (t as Map)['mois'].toString();
        paid[m] = ((paid[m] as num?) ?? 0) + (t['amount'] as num);
      }
      (e['paid'] as Map).forEach((k, v) => paid.putIfAbsent(k, () => v));
      e['paid'] = paid;
      changes++;
    }
    if (changes > 0) saved['_revision'] = _rev(saved) + 1;
    return _json(200, {
      'done': recus,
      'changed': changes,
      'ignored': <String>[],
      'auth_refused': false,
    });
  }

  // ANCIENNE route payment_sync.py : remplace paid + transactions de
  // l'élève, crée l'élève s'il est inconnu, N'INCRÉMENTE PAS la révision.
  http.Response _syncPaiementsAncien(http.Request req) {
    final body = json.decode(req.body) as Map<String, dynamic>;
    final code = (body['school_code'] as String).toLowerCase();
    final saved = ecoles[code];
    if (saved == null) return _json(404, {'error': 'pas de sauvegarde'});
    final year = (body['annee'] ?? saved['currentYear']).toString();
    final h = saved.putIfAbsent('history', () => <String, dynamic>{}) as Map;
    final yd = h.putIfAbsent(year, () => <String, dynamic>{}) as Map;
    final eleves = yd.putIfAbsent('eleves', () => <dynamic>[]) as List;
    final done = <String>[];
    for (final snap in (body['students'] as List)) {
      final s = snap as Map;
      final sid = s['id'].toString();
      Map? e;
      for (final x in eleves) {
        if ((x as Map)['id'].toString().toUpperCase() == sid.toUpperCase()) {
          e = x;
        }
      }
      if (e == null) {
        if (idsAutresEcoles.contains(sid)) {
          done.add(sid);
          continue;
        }
        e = {
          'id': sid,
          'nom': s['nom'],
          'postNom': s['postNom'],
          'prenom': s['prenom'],
          'classe': s['classe'],
          'section': s['section'],
          'paid': {},
          'transactions': [],
          'customFields': {},
        };
        eleves.add(e);
      }
      e['paid'] = _copie(s['paid']);
      e['transactions'] = _copie(s['transactions']);
      done.add(sid);
    }
    return _json(200, {'done': done, 'changed': done.length});
  }
}

// ---------------------------------------------------------------------------
// APPAREILS SIMULÉS
// ---------------------------------------------------------------------------
const String kCode = 'TESTECOLE';
const String kMdp = 'mdp-test';
late String dossierCourant;

class Appareil {
  final String nom;
  final String dossier;
  Appareil(this.nom)
      : dossier = Directory.systemTemp
      .createTempSync('sync_diag_${nom}_')
      .path;

  // Ouvre l'application sur cet appareil : relit SON fichier local (et donc
  // sa révision et sa syncBase), exactement comme au démarrage.
  Future<FraisScolaires> ouvrir() async {
    dossierCourant = dossier;
    final fs = FraisScolaires();
    await fs.loadData();
    return fs;
  }
}

late FauxServeur serveur;

Future<T> avecServeur<T>(Future<T> Function() f) =>
    http.runWithClient(f, () => MockClient(serveur.gerer));

Future<Map<String, dynamic>> sauvegarder(FraisScolaires fs,
    [String mdp = kMdp]) =>
    avecServeur(() => fs.backupToServer(kCode, mdp));
Future<Map<String, dynamic>> recuperer(FraisScolaires fs,
    [String mdp = kMdp]) =>
    avecServeur(() => fs.restoreFromServer(kCode, mdp));
Future<Map<String, dynamic>> synchroniser(FraisScolaires fs,
    [String mdp = kMdp]) =>
    avecServeur(() => fs.syncWithServer(kCode, mdp));

// Serveur injoignable (pas d'internet).
Future<T> horsLigne<T>(Future<T> Function() f) => http.runWithClient(
    f,
        () => MockClient(
            (_) async => throw const SocketException('pas de réseau')));

// Ce que ParentSyncService envoie automatiquement après un paiement
// (_snapshot de lib/services/parent_sync_service.dart).
Future<void> envoiAutoPaiements(FraisScolaires fs, List<Eleve> eleves) async {
  await avecServeur(() => http.post(
    Uri.parse('https://jsinf.onrender.com/school/sync_student_payments'),
    headers: {'Content-Type': 'application/json; charset=utf-8'},
    body: json.encode({
      'school_code': fs.schoolCode,
      'password': kMdp,
      'students': [
        for (final e in eleves)
          {
            'id': e.id,
            'nom': e.nom,
            'postNom': e.postNom,
            'prenom': e.prenom,
            'classe': e.classe,
            'section': e.section,
            'paid': e.paid,
            'transactions': e.transactions,
          }
      ],
    }),
  ));
}

double totalArgent(FraisScolaires fs) {
  double t = 0;
  for (final e in fs.currentData.eleves) {
    for (final tx in e.transactions) {
      t += (tx['amount'] as num).toDouble();
    }
  }
  return t;
}

double totalPaid(FraisScolaires fs) {
  double t = 0;
  for (final e in fs.currentData.eleves) {
    e.paid.forEach((k, v) => t += v);
  }
  return t;
}

Eleve eleveParNom(FraisScolaires fs, String nom) =>
    fs.currentData.eleves.firstWhere((e) => e.nom == nom);

List<Eleve> elevesNommes(FraisScolaires fs, String nom) =>
    fs.currentData.eleves.where((e) => e.nom == nom).toList();

String etatCanonique(FraisScolaires fs) {
  final eleves = [...fs.currentData.eleves]
    ..sort((a, b) => a.id.compareTo(b.id));
  return json.encode([
    for (final e in eleves)
      {
        ...e.toJson(),
        'transactions': ([...e.transactions]
          ..sort((a, b) => a['id'].toString().compareTo(b['id'].toString()))),
      }
  ]);
}

Future<void> payer(FraisScolaires fs, Eleve e, double montant) async {
  fs.handlePayment(e, 'Septembre', montant);
  await fs.saveData();
}

// Petite attente : les IDs de transactions sont basés sur l'horloge.
Future<void> pause() => Future<void>.delayed(const Duration(milliseconds: 3));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const canal = MethodChannel('plugins.flutter.io/path_provider');
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(canal, (MethodCall call) async {
    if (call.method == 'getApplicationDocumentsDirectory') {
      return dossierCourant;
    }
    return dossierCourant;
  });

  late Appareil a;
  late Appareil b;

  // Situation de départ commune : l'appareil A crée l'école (4 élèves),
  // sauvegarde ; l'appareil B récupère. Les deux partent du même serveur.
  Future<void> departCommun({int nbEleves = 4}) async {
    final fsA = await a.ouvrir();
    fsA.config.schoolName = 'Ecole Test';
    fsA.config.sections = ['Primaire'];
    fsA.config.feesBySection['Primaire'] = 10000;
    const noms = ['KABILA', 'MUKENDI', 'TSHIBANDA', 'ILUNGA', 'MBUYI', 'NGOY'];
    for (var i = 0; i < nbEleves; i++) {
      fsA.currentData.eleves.add(Eleve(
        id: fsA.generateLocalStudentId(noms[i]),
        nom: noms[i],
        postNom: 'P$i',
        prenom: 'Prenom$i',
        classe: '1ère',
        section: 'Primaire',
      ));
    }
    await fsA.saveData();
    final r = await sauvegarder(fsA);
    expect(r['success'], isTrue, reason: 'backup initial : $r');
    final fsB = await b.ouvrir();
    final rb = await recuperer(fsB);
    expect(rb['success'], isTrue, reason: 'restore initial B : $rb');
    expect(fsB.currentData.eleves.length, nbEleves);
  }

  setUp(() {
    serveur = FauxServeur();
    a = Appareil('A');
    b = Appareil('B');
  });

  // =========================================================================
  // 1. SCÉNARIO NORMAL — A : paiements ; B : informations + paiements,
  //    sur des élèves DIFFÉRENTS, sans envoi automatique des paiements.
  // =========================================================================
  test('1. cas normal : A paie, B saisit infos + paie, sync dans les deux '
      'ordres, plusieurs fois', () async {
    await departCommun();

    var fsA = await a.ouvrir();
    await payer(fsA, eleveParNom(fsA, 'KABILA'), 10000);
    await pause();
    await payer(fsA, eleveParNom(fsA, 'MUKENDI'), 5000);

    var fsB = await b.ouvrir();
    final t = eleveParNom(fsB, 'TSHIBANDA')
      ..pereNom = 'Papa T'
      ..mereNom = 'Maman T'
      ..adresse = 'Av. 30 juin';
    await payer(fsB, t, 7000);

    // B synchronise, puis A, puis B, puis A (2 tours).
    for (var tour = 0; tour < 2; tour++) {
      fsB = await b.ouvrir();
      expect((await synchroniser(fsB))['success'], isTrue);
      fsA = await a.ouvrir();
      expect((await synchroniser(fsA))['success'], isTrue);
    }
    fsB = await b.ouvrir();
    expect((await recuperer(fsB))['success'], isTrue);

    for (final fs in [fsA, fsB]) {
      expect(fs.currentData.eleves.length, 4, reason: 'nombre d\'élèves');
      expect(totalArgent(fs), 22000, reason: 'total transactions');
      expect(totalPaid(fs), 22000, reason: 'total paid');
      expect(eleveParNom(fs, 'TSHIBANDA').pereNom, 'Papa T');
      expect(eleveParNom(fs, 'TSHIBANDA').adresse, 'Av. 30 juin');
    }
    expect(etatCanonique(fsA), etatCanonique(fsB));

    // (d) idempotence : récupérer deux fois de suite ne change rien.
    final avant = etatCanonique(fsA);
    await recuperer(fsA);
    await recuperer(fsA);
    expect(etatCanonique(fsA), avant);
  });

  // =========================================================================
  // 2. SYMPTÔME 2 — B modifie des infos déjà remplies sur A.
  // =========================================================================
  test('2. infos élève MODIFIÉES sur B (déjà remplies sur A) : A doit les '
      'recevoir après récupération', () async {
    final fsA0 = await a.ouvrir();
    await departCommun();
    // A avait déjà rempli le nom du père (ancienne valeur).
    var fsA = await a.ouvrir();
    eleveParNom(fsA, 'ILUNGA').pereNom = 'Ancien nom';
    await fsA.saveData();
    expect((await synchroniser(fsA))['success'], isTrue);
    fsA0.toString();

    var fsB = await b.ouvrir();
    expect((await recuperer(fsB))['success'], isTrue);
    eleveParNom(fsB, 'ILUNGA')
      ..pereNom = 'Nouveau nom corrigé'
      ..adresse = 'Nouvelle adresse';
    await fsB.saveData();
    expect((await synchroniser(fsB))['success'], isTrue);

    fsA = await a.ouvrir();
    expect((await recuperer(fsA))['success'], isTrue);
    expect(eleveParNom(fsA, 'ILUNGA').adresse, 'Nouvelle adresse',
        reason: 'champ vide sur A : copié');
    expect(eleveParNom(fsA, 'ILUNGA').pereNom, 'Nouveau nom corrigé',
        reason: 'champ déjà rempli sur A : la correction faite sur B doit '
            'arriver');
  });

  test('2b. ... et la sauvegarde suivante de A ne doit pas effacer la '
      'correction de B sur le serveur', () async {
    await departCommun();
    var fsA = await a.ouvrir();
    eleveParNom(fsA, 'ILUNGA').pereNom = 'Ancien nom';
    await fsA.saveData();
    await synchroniser(fsA);
    var fsB = await b.ouvrir();
    await recuperer(fsB);
    eleveParNom(fsB, 'ILUNGA').pereNom = 'Nouveau nom corrigé';
    await fsB.saveData();
    await synchroniser(fsB);

    fsA = await a.ouvrir();
    await synchroniser(fsA); // récupère + sauvegarde
    // Un 3e ordinateur neuf voit exactement ce que contient le serveur.
    final c = await Appareil('C').ouvrir();
    await recuperer(c);
    expect(eleveParNom(c, 'ILUNGA').pereNom, 'Nouveau nom corrigé',
        reason: 'valeur sur le serveur après la sauvegarde de A');
  });

  test('2c. infos modifiées sur A ET sur B : A garde sa version, complète '
      'les champs vides, et un avertissement est affiché', () async {
    await departCommun();
    var fsB = await b.ouvrir();
    eleveParNom(fsB, 'ILUNGA')
      ..pereNom = 'Version B'
      ..adresse = 'Adresse B';
    await fsB.saveData();
    await synchroniser(fsB);
    var fsA = await a.ouvrir();
    eleveParNom(fsA, 'ILUNGA').pereNom = 'Version A';
    await fsA.saveData();
    final r = await recuperer(fsA);
    expect(eleveParNom(fsA, 'ILUNGA').pereNom, 'Version A');
    expect(eleveParNom(fsA, 'ILUNGA').adresse, 'Adresse B');
    expect((r['warnings'] as List).join(' '), contains('ILUNGA'));
  });

  test('2d. nom corrigé sur B : la correction arrive sur A', () async {
    await departCommun();
    var fsB = await b.ouvrir();
    final e = eleveParNom(fsB, 'MUKENDI');
    final id = e.id;
    e.prenom = 'Prenom1 Corrigé';
    await fsB.saveData();
    await synchroniser(fsB);
    var fsA = await a.ouvrir();
    await synchroniser(fsA);
    final ea = fsA.currentData.eleves.firstWhere((x) => x.id == id);
    expect(ea.prenom, 'Prenom1 Corrigé');
    expect(fsA.currentData.eleves.length, 4);
  });

  test('2e. modification faite sur A seulement : la récupération ne '
      'l\'écrase pas, et elle part au serveur', () async {
    await departCommun();
    var fsA = await a.ouvrir();
    eleveParNom(fsA, 'KABILA').mereNom = 'Maman K (A)';
    await fsA.saveData();
    await recuperer(fsA);
    expect(eleveParNom(fsA, 'KABILA').mereNom, 'Maman K (A)');
    await sauvegarder(fsA);
    final fsB = await b.ouvrir();
    await recuperer(fsB);
    expect(eleveParNom(fsB, 'KABILA').mereNom, 'Maman K (A)');
  });

  // =========================================================================
  // 3. SYMPTÔMES 1 et 5 — deux appareils inscrivent chacun un élève hors
  //    ligne : même préfixe de nom -> MÊME ID local.
  // =========================================================================
  test('3. inscriptions simultanées sur A et B (même ID généré) : aucun '
      'élève ne doit se multiplier ni absorber les paiements d\'un autre',
      () async {
    await departCommun();

    var fsA = await a.ouvrir();
    final pA = Eleve(
        id: fsA.generateLocalStudentId('MULUMBA'),
        nom: 'MULUMBA',
        postNom: 'Jean',
        prenom: 'Paul',
        classe: '1ère',
        section: 'Primaire');
    fsA.currentData.eleves.add(pA);
    await payer(fsA, pA, 10000);

    var fsB = await b.ouvrir();
    final pB = Eleve(
        id: fsB.generateLocalStudentId('MUTOMBO'),
        nom: 'MUTOMBO',
        postNom: 'Marie',
        prenom: 'Claire',
        classe: '1ère',
        section: 'Primaire');
    fsB.currentData.eleves.add(pB);
    await pause();
    await payer(fsB, pB, 3000);
    expect(pA.id, isNot(pB.id),
        reason: 'étape 3 : chaque ordinateur a son propre code dans les ID');

    for (var tour = 0; tour < 3; tour++) {
      fsA = await a.ouvrir();
      await synchroniser(fsA);
      fsB = await b.ouvrir();
      await synchroniser(fsB);
    }
    fsA = await a.ouvrir();
    await recuperer(fsA);

    for (final fs in [fsA, fsB]) {
      // ignore: avoid_print
      print('[3] ${fs == fsA ? "A" : "B"} : ${fs.currentData.eleves.map((e) => '${e.nom}(${e.id})=${e.transactions.fold<double>(0, (s, t) => s + (t['amount'] as num))}').join(', ')}');
    }
    for (final fs in [fsA, fsB]) {
      expect(fs.currentData.eleves.length, 6, reason: 'élèves');
      expect(elevesNommes(fs, 'MULUMBA').length, 1);
      expect(elevesNommes(fs, 'MUTOMBO').length, 1);
      expect(totalArgent(fs), 13000, reason: 'argent');
      expect(totalArgent(fs), totalPaid(fs));
      final ids = fs.currentData.eleves.map((e) => e.id).toSet();
      expect(ids.length, fs.currentData.eleves.length, reason: 'IDs uniques');
    }
  });

  test('3b. même cas, mais B synchronise EN PREMIER : l\'argent ne doit '
      'pas se multiplier', () async {
    await departCommun();
    var fsA = await a.ouvrir();
    final pA = Eleve(
        id: fsA.generateLocalStudentId('MULUMBA'),
        nom: 'MULUMBA',
        postNom: 'Jean',
        prenom: 'Paul',
        classe: '1ère',
        section: 'Primaire');
    fsA.currentData.eleves.add(pA);
    await payer(fsA, pA, 10000);
    var fsB = await b.ouvrir();
    final pB = Eleve(
        id: fsB.generateLocalStudentId('MUTOMBO'),
        nom: 'MUTOMBO',
        postNom: 'Marie',
        prenom: 'Claire',
        classe: '1ère',
        section: 'Primaire');
    fsB.currentData.eleves.add(pB);
    await pause();
    await payer(fsB, pB, 3000);

    for (var tour = 0; tour < 3; tour++) {
      fsB = await b.ouvrir();
      await synchroniser(fsB);
      fsA = await a.ouvrir();
      await synchroniser(fsA);
      for (final fs in [fsA, fsB]) {
        // ignore: avoid_print
        print('[3b tour $tour] ${fs == fsA ? "A" : "B"} : '
            '${fs.currentData.eleves.length} élèves, total ${totalArgent(fs)} : '
            '${fs.currentData.eleves.where((e) => e.nom.startsWith("MU") && e.nom != "MUKENDI").map((e) => '${e.nom}(${e.id})=${e.transactions.fold<double>(0, (s, t) => s + (t['amount'] as num))}').join(', ')}');
      }
    }
    for (final fs in [fsA, fsB]) {
      expect(totalArgent(fs), 13000, reason: 'argent réel = 13 000');
      expect(fs.currentData.eleves.length, 6, reason: 'élèves réels = 6');
      expect(elevesNommes(fs, 'MUTOMBO').length, 1);
      expect(elevesNommes(fs, 'MULUMBA').length, 1);
    }
  });

  for (final bPremier in [false, true]) {
    test('3c. filet de sécurité : MÊME ID forcé sur A et B '
        '(${bPremier ? "B" : "A"} synchronise en premier) : ni mélange ni '
        'multiplication, mêmes ID partout', () async {
      await departCommun();
      const idCommun = 'MU26E99';
      var fsA = await a.ouvrir();
      final pA = Eleve(
          id: idCommun, nom: 'MULUMBA', postNom: 'Jean', prenom: 'Paul',
          classe: '1ère', section: 'Primaire');
      fsA.currentData.eleves.add(pA);
      await payer(fsA, pA, 10000);
      final f = AutreFrais(id: 'F1', nom: 'Tenue', montant: 12000);
      fsA.autresFrais.add(f);
      await fsA.saveData();
      await fsA.payAutreFrais(frais: f, eleve: pA, montantSaisi: 4000);

      var fsB = await b.ouvrir();
      final pB = Eleve(
          id: idCommun, nom: 'MUTOMBO', postNom: 'Marie', prenom: 'Claire',
          classe: '1ère', section: 'Primaire');
      fsB.currentData.eleves.add(pB);
      await pause();
      await payer(fsB, pB, 3000);

      for (var tour = 0; tour < 3; tour++) {
        if (bPremier) {
          fsB = await b.ouvrir();
          await synchroniser(fsB);
          fsA = await a.ouvrir();
          await synchroniser(fsA);
        } else {
          fsA = await a.ouvrir();
          await synchroniser(fsA);
          fsB = await b.ouvrir();
          await synchroniser(fsB);
        }
      }
      fsA = await a.ouvrir();
      await recuperer(fsA);
      fsB = await b.ouvrir();
      await recuperer(fsB);

      double argentDe(FraisScolaires fs, String nom) => elevesNommes(fs, nom)
          .single
          .transactions
          .fold<double>(0, (s, t) => s + (t['amount'] as num));
      for (final fs in [fsA, fsB]) {
        expect(fs.currentData.eleves.length, 6);
        expect(elevesNommes(fs, 'MULUMBA').length, 1);
        expect(elevesNommes(fs, 'MUTOMBO').length, 1);
        expect(argentDe(fs, 'MULUMBA'), 10000, reason: 'pas de mélange');
        expect(argentDe(fs, 'MUTOMBO'), 3000, reason: 'pas de mélange');
        expect(totalArgent(fs), 13000);
        final ids = fs.currentData.eleves.map((e) => e.id).toSet();
        expect(ids.length, 6, reason: 'ID uniques');
        // Le paiement Autres Frais suit bien MULUMBA.
        final mul = eleveParNom(fs, 'MULUMBA');
        expect(fs.getAutresFraisPaiementsForYear().single.eleveId, mul.id);
      }
      expect(eleveParNom(fsA, 'MULUMBA').id, eleveParNom(fsB, 'MULUMBA').id,
          reason: 'mêmes ID sur les deux ordinateurs');
      expect(eleveParNom(fsA, 'MUTOMBO').id, eleveParNom(fsB, 'MUTOMBO').id);
    });
  }

  // =========================================================================
  // 4. SYMPTÔME 4 — envoi automatique des paiements (ParentSyncService) par
  //    un appareil EN RETARD : il remplace sur le serveur les paiements de
  //    l'élève sans changer la révision.
  // =========================================================================
  test('4. envoi automatique d\'un appareil en retard : aucun paiement ne '
      'doit disparaître', () async {
    await departCommun();

    // B encaisse 3 « jours » de paiements pour KABILA puis sauvegarde.
    var fsB = await b.ouvrir();
    final kB = eleveParNom(fsB, 'KABILA');
    await payer(fsB, kB, 3000);
    await pause();
    await payer(fsB, kB, 3000);
    await pause();
    await payer(fsB, kB, 3000);
    await envoiAutoPaiements(fsB, [kB]);
    expect((await synchroniser(fsB))['success'], isTrue);

    // A n'a pas récupéré depuis le départ. Il encaisse 1 000 pour KABILA :
    // l'envoi automatique part avec l'état de A (sans les paiements de B).
    var fsA = await a.ouvrir();
    final kA = eleveParNom(fsA, 'KABILA');
    await payer(fsA, kA, 1000);
    await envoiAutoPaiements(fsA, [kA]);

    // B récupère (révision inchangée sur le serveur).
    fsB = await b.ouvrir();
    await recuperer(fsB);
    fsA = await a.ouvrir();
    await synchroniser(fsA);
    fsB = await b.ouvrir();
    await synchroniser(fsB);

    for (final fs in [fsA, fsB]) {
      // ignore: avoid_print
      print('[4] ${fs == fsA ? "A" : "B"} : total ${totalArgent(fs)}');
    }
    for (final fs in [fsA, fsB]) {
      expect(totalArgent(fs), 10000,
          reason: '${fs.hashCode} : 3×3 000 (B) + 1 000 (A)');
    }
  });

  test('4b. envoi automatique puis sauvegarde complète d\'un autre appareil '
      '(même révision) : le paiement envoyé ne doit pas être écrasé',
      () async {
    await departCommun();
    var fsB = await b.ouvrir();
    final kB = eleveParNom(fsB, 'MUKENDI');
    await payer(fsB, kB, 4000);
    await envoiAutoPaiements(fsB, [kB]); // B ne fait pas de sauvegarde

    var fsA = await a.ouvrir();
    await payer(fsA, eleveParNom(fsA, 'ILUNGA'), 10000);
    final r = await sauvegarder(fsA); // même révision -> accepté
    expect(r['success'], isTrue, reason: '$r');

    // Le serveur doit encore contenir le paiement de B.
    final serv = serveur.ecoles[kCode.toLowerCase()]!;
    double totalServeur = 0;
    for (final y in (serv['history'] as Map).values) {
      for (final e in ((y as Map)['eleves'] as List)) {
        for (final t in ((e as Map)['transactions'] as List)) {
          totalServeur += ((t as Map)['amount'] as num).toDouble();
        }
      }
    }
    expect(totalServeur, 14000,
        reason: 'paiement de B (4 000) présent sur le serveur');
  });

  test('4c. même scénario que 4 avec l\'application corrigée (étape 1 : '
      'aucun envoi automatique) : aucun paiement perdu', () async {
    await departCommun();
    var fsB = await b.ouvrir();
    final kB = eleveParNom(fsB, 'KABILA');
    await payer(fsB, kB, 3000);
    await pause();
    await payer(fsB, kB, 3000);
    await pause();
    await payer(fsB, kB, 3000);
    expect((await synchroniser(fsB))['success'], isTrue);

    var fsA = await a.ouvrir(); // en retard, ne récupère pas
    await payer(fsA, eleveParNom(fsA, 'KABILA'), 1000);

    fsB = await b.ouvrir();
    await recuperer(fsB);
    fsA = await a.ouvrir();
    await synchroniser(fsA);
    fsB = await b.ouvrir();
    await synchroniser(fsB);
    for (final fs in [fsA, fsB]) {
      expect(totalArgent(fs), 10000);
      expect(totalPaid(fs), 10000);
    }
  });

  // =========================================================================
  // 5. Conflit d'ID avec une AUTRE école : le serveur renomme l'élève.
  // =========================================================================
  test('5. ID renommé par le serveur (conflit avec une autre école) : B ne '
      'doit pas dupliquer l\'élève', () async {
    await departCommun();
    var fsA = await a.ouvrir();
    final k = eleveParNom(fsA, 'KABILA');
    final String ancienId = k.id;
    serveur.idsAutresEcoles.add(ancienId); // une autre école a pris cet ID
    await payer(fsA, k, 2000);
    expect((await synchroniser(fsA))['success'], isTrue);
    fsA = await a.ouvrir();
    expect(eleveParNom(fsA, 'KABILA').id, isNot(ancienId),
        reason: 'A a reçu la correction');

    // B (ancien ID) encaisse pour KABILA, puis synchronise.
    var fsB = await b.ouvrir();
    final kB = eleveParNom(fsB, 'KABILA');
    await payer(fsB, kB, 5000);
    await envoiAutoPaiements(fsB, [kB]);
    await synchroniser(fsB);
    fsA = await a.ouvrir();
    await synchroniser(fsA);
    fsB = await b.ouvrir();
    await recuperer(fsB);

    for (final fs in [fsA, fsB]) {
      expect(elevesNommes(fs, 'KABILA').length, 1, reason: 'pas de doublon');
      expect(fs.currentData.eleves.length, 4);
      expect(totalArgent(fs), 7000);
    }
  });

  // =========================================================================
  // 6. Correction d'orthographe du nom sur B pour un élève inscrit sur A.
  // =========================================================================
  test('6. nom corrigé sur B (élève récent de A) : pas de doublon', () async {
    await departCommun();
    var fsA = await a.ouvrir();
    final n = Eleve(
        id: fsA.generateLocalStudentId('KASONGO'),
        nom: 'KASONGO',
        postNom: 'Mwamba',
        prenom: 'Eric',
        classe: '1ère',
        section: 'Primaire');
    fsA.currentData.eleves.add(n);
    await payer(fsA, n, 8000);
    await synchroniser(fsA);

    var fsB = await b.ouvrir();
    await recuperer(fsB);
    final nb = fsB.currentData.eleves.firstWhere((e) => e.id == n.id);
    nb.nom = 'KASONGO';
    nb.postNom = 'Mwambay'; // correction d'orthographe
    await fsB.saveData();
    await synchroniser(fsB);

    // A se déconnecte / reconnecte entre-temps (base effacée) puis... non :
    // A récupère simplement.
    fsA = await a.ouvrir();
    await synchroniser(fsA);
    fsB = await b.ouvrir();
    await recuperer(fsB);
    for (final fs in [fsA, fsB]) {
      expect(fs.currentData.eleves.length, 5);
      expect(totalArgent(fs), 8000);
    }
  });

  // =========================================================================
  // 7. Déconnexion / reconnexion.
  // =========================================================================
  test('7. déconnexion (sauvegarde puis effacement) et reconnexion : rien '
      'ne se perd, rien ne se multiplie', () async {
    await departCommun();
    var fsA = await a.ouvrir();
    await payer(fsA, eleveParNom(fsA, 'KABILA'), 6000);
    var fsB = await b.ouvrir();
    eleveParNom(fsB, 'MUKENDI').mereNom = 'Maman M';
    await payer(fsB, eleveParNom(fsB, 'MUKENDI'), 2500);
    await synchroniser(fsB);

    // A : déconnexion (comme settings_screen : backup puis clearLocalData).
    fsA = await a.ouvrir();
    final r = await sauvegarder(fsA);
    expect(r['success'], isTrue, reason: '$r');
    await fsA.clearLocalData();
    // Reconnexion : nouvelle ouverture puis récupération.
    fsA = await a.ouvrir();
    expect(fsA.currentData.eleves, isEmpty);
    expect((await recuperer(fsA))['success'], isTrue);
    expect(fsA.currentData.eleves.length, 4);
    expect(totalArgent(fsA), 8500);
    expect(eleveParNom(fsA, 'MUKENDI').mereNom, 'Maman M');

    // Deuxième déconnexion / reconnexion.
    await sauvegarder(fsA);
    await fsA.clearLocalData();
    fsA = await a.ouvrir();
    await recuperer(fsA);
    expect(fsA.currentData.eleves.length, 4);
    expect(totalArgent(fsA), 8500);

    fsB = await b.ouvrir();
    await synchroniser(fsB);
    expect(fsB.currentData.eleves.length, 4);
    expect(totalArgent(fsB), 8500);
  });

  test('7b. reconnexion sur A pendant que B a encore des paiements non '
      'sauvegardés', () async {
    await departCommun();
    var fsB = await b.ouvrir();
    await payer(fsB, eleveParNom(fsB, 'NGOY'.isEmpty ? '' : 'ILUNGA'), 4000);
    var fsA = await a.ouvrir();
    await payer(fsA, eleveParNom(fsA, 'KABILA'), 1000);
    await sauvegarder(fsA);
    await fsA.clearLocalData();
    fsA = await a.ouvrir();
    await recuperer(fsA);
    fsB = await b.ouvrir();
    await synchroniser(fsB);
    fsA = await a.ouvrir();
    await synchroniser(fsA);
    for (final fs in [fsA, fsB]) {
      expect(totalArgent(fs), 5000);
      expect(fs.currentData.eleves.length, 4);
    }
  });

  // =========================================================================
  // 8. Les deux appareils encaissent le MÊME élève, le même mois.
  // =========================================================================
  test('8. A et B encaissent le même élève le même mois : total exact, '
      'idempotent', () async {
    await departCommun();
    var fsA = await a.ouvrir();
    await payer(fsA, eleveParNom(fsA, 'MUKENDI'), 6000);
    var fsB = await b.ouvrir();
    await pause();
    await payer(fsB, eleveParNom(fsB, 'MUKENDI'), 6000);
    for (var i = 0; i < 2; i++) {
      fsA = await a.ouvrir();
      await synchroniser(fsA);
      fsB = await b.ouvrir();
      await synchroniser(fsB);
    }
    fsA = await a.ouvrir();
    await recuperer(fsA);
    for (final fs in [fsA, fsB]) {
      expect(totalArgent(fs), 12000);
      expect(totalPaid(fs), 12000);
    }
    final avant = etatCanonique(fsA);
    await recuperer(fsA);
    expect(etatCanonique(fsA), avant, reason: 'idempotence');
  });

  // =========================================================================
  // 9. Élève supprimé (archivé) sur A pendant que B l'encaisse.
  // =========================================================================
  test('9. élève archivé sur A, payé sur B : il ne doit pas revenir en '
      'double', () async {
    await departCommun();
    var fsA = await a.ouvrir();
    await fsA.archiverEtSupprimerEleve(eleveParNom(fsA, 'ILUNGA'));
    await synchroniser(fsA);
    var fsB = await b.ouvrir();
    await payer(fsB, eleveParNom(fsB, 'ILUNGA'), 2000);
    await synchroniser(fsB);
    fsA = await a.ouvrir();
    await synchroniser(fsA);
    fsB = await b.ouvrir();
    await recuperer(fsB);
    expect(elevesNommes(fsA, 'ILUNGA').length,
        elevesNommes(fsB, 'ILUNGA').length,
        reason: 'A et B doivent montrer la même chose');
    expect(fsA.currentData.eleves.length, fsB.currentData.eleves.length);
  });

  // =========================================================================
  // 10. Annulation d'une entrée (modification « sur place ») faite sur B.
  // =========================================================================
  test('10. entrée annulée sur B : A doit voir l\'annulation, et ne pas la '
      'défaire au serveur', () async {
    await departCommun();
    var fsA = await a.ouvrir();
    fsA.config.administrations = [Administration(nom: 'Activités', pourcentage: 100)];
    await fsA.saveData();
    final err = await fsA.addEntree(
        montant: 50000,
        type: kEntreeDon,
        justification: 'Don parent',
        rubrique: 'Activités');
    expect(err, isNull);
    await synchroniser(fsA);
    var fsB = await b.ouvrir();
    await recuperer(fsB);
    final id = fsB.entreesByYear[fsB.currentYear]!.single.id;
    expect(await fsB.annulerEntree(id, 'Erreur de saisie'), isNull);
    await synchroniser(fsB);
    fsA = await a.ouvrir();
    await synchroniser(fsA);
    expect(fsA.entreesByYear[fsA.currentYear]!.single.annulee, isTrue,
        reason: 'annulation faite sur B');
    final c = await Appareil('C').ouvrir();
    await recuperer(c);
    expect(c.entreesByYear[c.currentYear]!.single.annulee, isTrue,
        reason: 'annulation toujours présente sur le serveur');
  });

  // =========================================================================
  // 11. Modification du montant d'un paiement « Autres frais » sur B.
  // =========================================================================
  test('11. montant d\'un paiement Autres Frais modifié sur B : propagé à A',
      () async {
    await departCommun();
    var fsA = await a.ouvrir();
    final f = AutreFrais(id: 'F1', nom: 'Tenue', montant: 12000);
    fsA.autresFrais.add(f);
    await fsA.saveData();
    await fsA.payAutreFrais(
        frais: f, eleve: eleveParNom(fsA, 'KABILA'), montantSaisi: 5000);
    await synchroniser(fsA);
    var fsB = await b.ouvrir();
    await recuperer(fsB);
    final p = fsB.getAutresFraisPaiementsForYear().single;
    await fsB.modifierMontantPaiementAutreFrais(
        paiement: p, eleve: eleveParNom(fsB, 'KABILA'), newMontant: 3000);
    await synchroniser(fsB);
    fsA = await a.ouvrir();
    await synchroniser(fsA);
    expect(fsA.getAutresFraisPaiementsForYear().single.montant, 3000);
  });

  // =========================================================================
  // 12. ID en double (inscriptions simultanées) + envoi automatique.
  // =========================================================================
  test('12. ID en double + envoi automatique des paiements : l\'argent ne '
      'doit pas se multiplier', () async {
    await departCommun();
    var fsA = await a.ouvrir();
    final pA = Eleve(
        id: fsA.generateLocalStudentId('MULUMBA'),
        nom: 'MULUMBA', postNom: 'Jean', prenom: 'Paul',
        classe: '1ère', section: 'Primaire');
    fsA.currentData.eleves.add(pA);
    await payer(fsA, pA, 10000);
    await envoiAutoPaiements(fsA, [pA]);

    var fsB = await b.ouvrir();
    final pB = Eleve(
        id: fsB.generateLocalStudentId('MUTOMBO'),
        nom: 'MUTOMBO', postNom: 'Marie', prenom: 'Claire',
        classe: '1ère', section: 'Primaire');
    fsB.currentData.eleves.add(pB);
    await pause();
    await payer(fsB, pB, 3000);
    await envoiAutoPaiements(fsB, [pB]);

    for (var tour = 0; tour < 3; tour++) {
      fsA = await a.ouvrir();
      await synchroniser(fsA);
      await envoiAutoPaiements(fsA, fsA.currentData.eleves);
      fsB = await b.ouvrir();
      await synchroniser(fsB);
      await envoiAutoPaiements(fsB, fsB.currentData.eleves);
    }
    fsA = await a.ouvrir();
    await recuperer(fsA);
    for (final fs in [fsA, fsB]) {
      // ignore: avoid_print
      print('[12] ${fs == fsA ? "A" : "B"} : ${fs.currentData.eleves.length} '
          'élèves, total ${totalArgent(fs)}, paid ${totalPaid(fs)} : '
          '${fs.currentData.eleves.where((e) => e.nom.startsWith("MU") && e.nom != "MUKENDI").map((e) => '${e.nom}(${e.id})=${e.transactions.fold<double>(0, (s, t) => s + (t['amount'] as num))}').join(', ')}');
    }
    for (final fs in [fsA, fsB]) {
      expect(totalArgent(fs), 13000);
      expect(fs.currentData.eleves.length, 6);
    }
  });

  // =========================================================================
  // ÉTAPE 5a — copies de sécurité, journal, annulation d'une récupération
  // =========================================================================
  test('5a-1. les 30 copies de sécurité les plus récentes sont gardées',
      () async {
    await departCommun();
    final fsA = await a.ouvrir();
    for (var i = 0; i < 35; i++) {
      await recuperer(fsA);
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
    expect(await fsA.nombreCopiesSecurite(), kNbCopiesSecurite);
    expect(kNbCopiesSecurite, 30);
  });

  test('5a-2. journal : chaque opération est notée, avec « autre '
      'ordinateur » quand il a fallu récupérer avant d\'envoyer', () async {
    await departCommun();
    var fsB = await b.ouvrir();
    await payer(fsB, eleveParNom(fsB, 'KABILA'), 1000);
    await sauvegarder(fsB);
    var fsA = await a.ouvrir();
    await payer(fsA, eleveParNom(fsA, 'MUKENDI'), 2000);
    final r = await sauvegarder(fsA); // A est en retard -> récupère d'abord
    expect(r['success'], isTrue);
    expect(r['autreOrdinateur'], isTrue);
    await synchroniser(fsA);
    await fsA.clearLocalData();
    fsA = await a.ouvrir();
    final j = await fsA.lireJournalSync();
    expect(j.map((e) => e['action']).toList(),
        ['deconnexion', 'synchronisation', 'sauvegarde', 'sauvegarde'],
        reason: 'du plus récent au plus ancien');
    expect(j[2]['autre_ordinateur'], isTrue);
    expect(j[2]['succes'], isTrue);
    expect((j[0]['resume'] as Map)['eleves'], 4);
  });

  test('5a-3. annuler la dernière récupération remet exactement l\'état '
      'd\'avant (données, révision)', () async {
    await departCommun();
    var fsB = await b.ouvrir();
    eleveParNom(fsB, 'ILUNGA').adresse = 'Adresse B';
    await payer(fsB, eleveParNom(fsB, 'ILUNGA'), 5000);
    await synchroniser(fsB);

    var fsA = await a.ouvrir();
    await payer(fsA, eleveParNom(fsA, 'KABILA'), 1500);
    final avant = etatCanonique(fsA);
    final resumeAvant = fsA.resumeSynchronisation();
    await recuperer(fsA);
    expect(etatCanonique(fsA), isNot(avant));
    final r = await fsA.annulerDerniereRecuperation();
    expect(r['success'], isTrue, reason: '$r');
    expect(etatCanonique(fsA), avant);
    expect(fsA.resumeSynchronisation(), resumeAvant);
    // L'état restauré est bien écrit sur le disque.
    fsA = await a.ouvrir();
    expect(etatCanonique(fsA), avant);
    // La sauvegarde suivante doit d'abord récupérer à nouveau (révision
    // d'avant) : rien de B ne se perd.
    expect((await sauvegarder(fsA))['success'], isTrue);
    fsB = await b.ouvrir();
    await recuperer(fsB);
    expect(totalArgent(fsB), 6500);
    expect(eleveParNom(fsB, 'ILUNGA').adresse, 'Adresse B');
  });

  // =========================================================================
  // ÉTAPE 5b — résumé avant / après, contrôle, blocage
  // =========================================================================
  test('5b-1. récupération normale : résumé exact, aucune anomalie', () async {
    await departCommun();
    var fsB = await b.ouvrir();
    await payer(fsB, eleveParNom(fsB, 'KABILA'), 4000);
    await synchroniser(fsB);
    final fsA = await a.ouvrir();
    await payer(fsA, eleveParNom(fsA, 'MUKENDI'), 1000);
    final r = await recuperer(fsA);
    expect(r['success'], isTrue);
    expect(r['bloquant'], isFalse);
    expect(r['anomalies'], isEmpty);
    final res = r['resume'] as Map;
    expect((res['avant'] as Map)['argent'], 1000);
    expect((res['serveur'] as Map)['argent'], 4000);
    expect((res['apres'] as Map)['argent'], 5000);
    expect((res['apres'] as Map)['eleves'], 4);
  });

  test('5b-2. serveur appauvri par un autre ordinateur : la synchronisation '
      's\'arrête AVANT d\'envoyer, puis annulation possible', () async {
    await departCommun();
    var fsA = await a.ouvrir();
    for (final nom in ['KABILA', 'MUKENDI', 'TSHIBANDA', 'ILUNGA']) {
      await payer(fsA, eleveParNom(fsA, nom), 10000);
      await pause();
    }
    expect((await synchroniser(fsA))['success'], isTrue);
    // Un ancien ordinateur a écrasé le serveur en perdant 3 paiements sur 4.
    final serv = serveur.ecoles[kCode.toLowerCase()]!;
    final eleves = ((serv['history'] as Map)[fsA.currentYear] as Map)['eleves']
    as List;
    for (final e in eleves.skip(1)) {
      (e as Map)['transactions'] = [];
      e['paid'] = {};
    }
    serv['_revision'] = (serv['_revision'] as int) + 1;
    final backupsAvant = serveur.nbBackups;
    final etatAvant = etatCanonique(fsA);

    fsA = await a.ouvrir();
    await payer(fsA, eleveParNom(fsA, 'KABILA'), 500);
    final etatAvantSync = etatCanonique(fsA);
    final r = await synchroniser(fsA);
    expect(r['success'], isFalse);
    expect(r['code'], 'ANOMALIE_FUSION');
    expect((r['anomalies'] as List).first['niveau'], 'bloquant');
    expect(serveur.nbBackups, backupsAvant, reason: 'rien envoyé au serveur');

    final ann = await fsA.annulerDerniereRecuperation();
    expect(ann['success'], isTrue);
    expect(etatCanonique(fsA), etatAvantSync);
    expect(etatAvant, isNot(etatAvantSync));
    final j = await fsA.lireJournalSync(max: 2);
    expect(j.first['action'], 'annulation_recuperation');
    expect(j[1]['code'], 'ANOMALIE_FUSION');
  });

  test('5b-3. une annulation faite sur un autre ordinateur : simple '
      'avertissement, la synchronisation continue', () async {
    await departCommun();
    var fsA = await a.ouvrir();
    await payer(fsA, eleveParNom(fsA, 'KABILA'), 2000);
    for (final nom in ['MUKENDI', 'TSHIBANDA', 'ILUNGA']) {
      for (var k = 0; k < 3; k++) {
        await payer(fsA, eleveParNom(fsA, nom), 10000);
        await pause();
      }
    }
    await synchroniser(fsA);
    var fsB = await b.ouvrir();
    await recuperer(fsB);
    final k = eleveParNom(fsB, 'KABILA');
    k.transactions.clear();
    k.paid.clear();
    await fsB.saveData();
    await synchroniser(fsB);
    fsA = await a.ouvrir();
    final r = await synchroniser(fsA);
    expect(r['success'], isTrue, reason: '$r');
    final niveaux = (r['anomalies'] as List?)?.map((x) => x['niveau']) ?? [];
    expect(niveaux, isNot(contains('bloquant')));
    expect(totalArgent(fsA), 90000);
  });

  test('5b-4. contrôle des chiffres (cas types)', () {
    List<String> niveaux(Map<String, num> avant, Map<String, num> serveur,
        Map<String, num>? base, Map<String, num> apres) =>
        FraisScolairesServices.controlerFusion(
            avant: avant, serveur: serveur, base: base, apres: apres)
            .map((x) => '${x['cle']}:${x['niveau']}')
            .toList();
    Map<String, num> r(num e, num a) => {'eleves': e, 'argent': a};
    // union normale
    expect(niveaux(r(4, 1000), r(4, 4000), r(4, 0), r(4, 5000)), isEmpty);
    // reconnexion (ordinateur vide)
    expect(niveaux(r(0, 0), r(4, 4000), null, r(4, 4000)), isEmpty);
    // multiplication : 13 000 attendus, 16 000 obtenus
    expect(niveaux(r(5, 10000), r(5, 3000), r(4, 0), r(6, 16000)),
        contains('argent:bloquant'));
    // élèves multipliés
    expect(niveaux(r(4, 0), r(4, 0), r(4, 0), r(8, 0)),
        contains('eleves:bloquant'));
    // grosse perte
    expect(niveaux(r(4, 40000), r(4, 10000), r(4, 40000), r(4, 10000)),
        contains('argent:bloquant'));
    // petite baisse (annulation ailleurs)
    expect(niveaux(r(4, 40000), r(4, 38000), r(4, 40000), r(4, 38000)),
        ['argent:attention']);
  });

  // =========================================================================
  // ÉTAPE 5c — détecteur de doublons, réparation sûre
  // =========================================================================
  test('5c-1. fiche en double VIDE : détectée et archivée, argent intact',
      () async {
    await departCommun();
    final fsA = await a.ouvrir();
    final k = eleveParNom(fsA, 'KABILA');
    await payer(fsA, k, 3000);
    fsA.currentData.eleves.add(Eleve(
        id: 'KA26EZZ9', nom: k.nom, postNom: k.postNom, prenom: k.prenom,
        classe: k.classe, section: k.section));
    await fsA.saveData();

    final d = fsA.detecterDoublons();
    expect(d.length, 1);
    expect(d.single['type'], 'eleve');
    expect(d.single['aArchiver'], ['KA26EZZ9']);
    expect(await fsA.reparerDoublonsSurs(), 1);
    expect(fsA.currentData.eleves.length, 4);
    expect(eleveParNom(fsA, 'KABILA').id, k.id);
    expect(totalArgent(fsA), 3000);
    expect(fsA.elevesSupprimesData.eleves.map((e) => e.id), ['KA26EZZ9']);
    expect(fsA.detecterDoublons(), isEmpty);
    expect((await fsA.lireJournalSync(max: 1)).single['action'],
        'reparation_doublons');

    // L'archivage se propage à l'autre ordinateur.
    await synchroniser(fsA);
    final fsB = await b.ouvrir();
    await recuperer(fsB);
    expect(elevesNommes(fsB, 'KABILA').length, 1);
  });

  test('5c-2. deux fiches avec des paiements : signalées, jamais réparées '
      'automatiquement', () async {
    await departCommun();
    final fsA = await a.ouvrir();
    final k = eleveParNom(fsA, 'KABILA');
    await payer(fsA, k, 3000);
    final dbl = Eleve(
        id: 'KA26EZZ9', nom: k.nom, postNom: k.postNom, prenom: k.prenom,
        classe: k.classe, section: k.section);
    fsA.currentData.eleves.add(dbl);
    await pause();
    await payer(fsA, dbl, 2000);
    final d = fsA.detecterDoublons();
    expect(d.single['aArchiver'], isEmpty);
    expect(await fsA.reparerDoublonsSurs(), 0);
    expect(fsA.currentData.eleves.length, 5);
    expect(totalArgent(fsA), 5000);
  });

  test('5c-3. paiements identiques le même jour : signalés, jamais '
      'supprimés', () async {
    await departCommun();
    final fsA = await a.ouvrir();
    final k = eleveParNom(fsA, 'MUKENDI');
    await payer(fsA, k, 2000);
    await pause();
    // même date, même mois (Septembre pas encore soldé), même montant
    final t = Map<String, dynamic>.from(k.transactions.first)
      ..['id'] = 'TXDOUBLE';
    k.transactions.add(t);
    k.paid['Septembre'] = 4000;
    await fsA.saveData();
    final d = fsA.detecterDoublons();
    expect(d.single['type'], 'transactions');
    expect((d.single['ids'] as List).length, 2);
    expect(await fsA.reparerDoublonsSurs(), 0);
    expect(totalArgent(fsA), 4000);
  });

  // =========================================================================
  // CHANGEMENT DU MOT DE PASSE — enregistré sur le serveur
  // =========================================================================
  String mdpServeur() =>
      serveur.ecoles[kCode.toLowerCase()]!['backup_password'] as String;

  test('MP-1. changement sur A : le serveur prend le nouveau ; B est refusé '
      'avec l\'ancien, vérifie le nouveau et reprend sans rien perdre',
      () async {
    await departCommun();
    var fsB = await b.ouvrir();
    await payer(fsB, eleveParNom(fsB, 'KABILA'), 1000);
    var fsA = await a.ouvrir();
    await payer(fsA, eleveParNom(fsA, 'MUKENDI'), 2000);
    final r = await avecServeur(
            () => fsA.changerMotDePasse(kCode, kMdp, 'nouveau-mdp'));
    expect(r['success'], isTrue, reason: '$r');
    expect(r['motDePasseChange'], isTrue);
    expect(mdpServeur(), 'nouveau-mdp');

    // A continue avec le nouveau mot de passe.
    expect((await synchroniser(fsA, 'nouveau-mdp'))['success'], isTrue);

    // B a encore l'ancien : refus clair, rien n'est modifié chez B.
    fsB = await b.ouvrir();
    final rb = await synchroniser(fsB);
    expect(rb['success'], isFalse);
    expect(rb['code'], 'MOT_DE_PASSE_REFUSE');
    expect(totalArgent(fsB), 1000);
    expect((await avecServeur(() =>
        fsB.verifierMotDePasseServeur(kCode, kMdp)))['valid'], isFalse);
    expect((await avecServeur(() =>
        fsB.verifierMotDePasseServeur(kCode, 'nouveau-mdp')))['valid'], isTrue);
    expect((await synchroniser(fsB, 'nouveau-mdp'))['success'], isTrue);

    fsA = await a.ouvrir();
    await recuperer(fsA, 'nouveau-mdp');
    for (final fs in [fsA, fsB]) {
      expect(totalArgent(fs), 3000);
    }
    expect(mdpServeur(), 'nouveau-mdp');
    final j = await fsA.lireJournalSync(max: 50);
    expect(j.any((e) => e['action'] == 'changement_mot_de_passe'), isTrue);
    expect(json.encode(j), isNot(contains('nouveau-mdp')),
        reason: 'jamais de mot de passe dans le journal');
  });

  test('MP-2. B avait sauvegardé entre-temps : le changement récupère '
      'd\'abord, rien de B ne se perd', () async {
    await departCommun();
    var fsB = await b.ouvrir();
    await payer(fsB, eleveParNom(fsB, 'ILUNGA'), 4000);
    await sauvegarder(fsB);
    final fsA = await a.ouvrir();
    final r = await avecServeur(
            () => fsA.changerMotDePasse(kCode, kMdp, 'nouveau-mdp'));
    expect(r['success'], isTrue, reason: '$r');
    expect(totalArgent(fsA), 4000);
    final c = await Appareil('C').ouvrir();
    await recuperer(c, 'nouveau-mdp');
    expect(totalArgent(c), 4000);
  });

  test('MP-3. ancien mot de passe déjà refusé par le serveur : rien ne '
      'change', () async {
    await departCommun();
    serveur.ecoles[kCode.toLowerCase()]!['backup_password'] = 'change-ailleurs';
    final fsA = await a.ouvrir();
    final r = await avecServeur(
            () => fsA.changerMotDePasse(kCode, kMdp, 'nouveau-mdp'));
    expect(r['success'], isFalse);
    expect(r['code'], 'MOT_DE_PASSE_REFUSE');
    expect(r['error'], contains('autre ordinateur'));
    expect(mdpServeur(), 'change-ailleurs');
  });

  test('MP-4. sans internet : changement refusé, serveur inchangé', () async {
    await departCommun();
    final fsA = await a.ouvrir();
    final r = await horsLigne(
            () => fsA.changerMotDePasse(kCode, kMdp, 'nouveau-mdp'));
    expect(r['success'], isFalse);
    expect(mdpServeur(), kMdp);
    expect((await synchroniser(fsA))['success'], isTrue,
        reason: "l'ancien mot de passe marche toujours");
  });

  test('MP-5. nouveau mot de passe trop court ou identique : refusé sans '
      'appel au serveur', () async {
    await departCommun();
    final fsA = await a.ouvrir();
    final avant = serveur.nbBackups;
    expect((await avecServeur(
            () => fsA.changerMotDePasse(kCode, kMdp, 'abc')))['success'], isFalse);
    expect((await avecServeur(
            () => fsA.changerMotDePasse(kCode, kMdp, kMdp)))['success'], isFalse);
    expect(serveur.nbBackups, avant);
    expect(mdpServeur(), kMdp);
  });

  // =========================================================================
  // SORTIE SÛRE SANS INTERNET — export complet, déconnexion, import
  // =========================================================================
  String cheminExport() =>
      '${Directory.systemTemp.createTempSync('export_cle_usb_').path}/'
          'sauvegarde.json';

  test('EX-1. sans internet : export vérifié, déconnexion, reconnexion, '
      'récupération puis import : rien n\'est perdu, rien n\'est doublé',
      () async {
    await departCommun();
    var fsB = await b.ouvrir();
    await payer(fsB, eleveParNom(fsB, 'TSHIBANDA'), 3000);
    await synchroniser(fsB);

    var fsA = await a.ouvrir();
    await payer(fsA, eleveParNom(fsA, 'KABILA'), 6000);
    eleveParNom(fsA, 'KABILA').pereNom = 'Papa K';
    final f = AutreFrais(id: 'F1', nom: 'Tenue', montant: 12000);
    fsA.autresFrais.add(f);
    await fsA.saveData();
    await fsA.payAutreFrais(
        frais: f, eleve: eleveParNom(fsA, 'KABILA'), montantSaisi: 4000);

    // Pas d'internet : la sauvegarde échoue.
    expect((await horsLigne(() => fsA.backupToServer(kCode, kMdp)))['success'],
        isFalse);
    final chemin = cheminExport();
    final ex = await fsA.exporterSauvegardeComplete(chemin);
    expect(ex['success'], isTrue, reason: '$ex');
    final texte = File(chemin).readAsStringSync();
    expect(texte, isNot(contains(kMdp)), reason: 'jamais le mot de passe');
    await fsA.clearLocalData();

    // Reconnexion (internet revenu) : récupération du serveur, puis import.
    fsA = await a.ouvrir();
    await recuperer(fsA);
    expect(totalArgent(fsA), 3000, reason: 'seulement ce que le serveur a');
    final im = await fsA.importerSauvegardeComplete(chemin);
    expect(im['success'], isTrue, reason: '$im');
    expect(im['mode'], 'fusion');
    expect(im['bloquant'], isFalse, reason: '${im['anomalies']}');
    expect(totalArgent(fsA), 9000);
    expect(fsA.currentData.eleves.length, 4);
    expect(eleveParNom(fsA, 'KABILA').pereNom, 'Papa K');
    expect(fsA.getAutresFraisPaiementsForYear().single.montant, 4000);

    // Importer une deuxième fois ne change rien.
    final avant = etatCanonique(fsA);
    await fsA.importerSauvegardeComplete(chemin);
    expect(etatCanonique(fsA), avant);

    // La sauvegarde suivante envoie ce qui manquait.
    expect((await sauvegarder(fsA))['success'], isTrue);
    fsB = await b.ouvrir();
    await recuperer(fsB);
    expect(totalArgent(fsB), 9000);
    expect(fsB.getAutresFraisPaiementsForYear().single.montant, 4000);
  });

  test('EX-2. import sur l\'ordinateur encore vide : état exact d\'avant la '
      'déconnexion, puis synchronisation normale', () async {
    await departCommun();
    var fsA = await a.ouvrir();
    await payer(fsA, eleveParNom(fsA, 'MUKENDI'), 2500);
    final avant = etatCanonique(fsA);
    final chemin = cheminExport();
    expect((await fsA.exporterSauvegardeComplete(chemin))['success'], isTrue);
    await fsA.clearLocalData();
    fsA = await a.ouvrir();
    final im = await fsA.importerSauvegardeComplete(chemin);
    expect(im['success'], isTrue);
    expect(im['mode'], 'restauration');
    expect(etatCanonique(fsA), avant);
    expect((await synchroniser(fsA))['success'], isTrue);
    final fsB = await b.ouvrir();
    await recuperer(fsB);
    expect(totalArgent(fsB), 2500);
  });

  test('EX-3. fichier invalide ou d\'une autre école : refusé, rien ne '
      'change', () async {
    await departCommun();
    final fsA = await a.ouvrir();
    final avant = etatCanonique(fsA);
    final dir = Directory.systemTemp.createTempSync('export_invalide_').path;
    File('$dir/pasunexport.json').writeAsStringSync('{"history": {}}');
    File('$dir/casse.json').writeAsStringSync('{ pas du json');
    final autre = cheminExport();
    await fsA.exporterSauvegardeComplete(autre);
    final d = json.decode(File(autre).readAsStringSync()) as Map;
    d['schoolCode'] = 'AUTREECOLE';
    File(autre).writeAsStringSync(json.encode(d));
    for (final c in ['$dir/pasunexport.json', '$dir/casse.json', autre]) {
      final r = await fsA.importerSauvegardeComplete(c);
      expect(r['success'], isFalse, reason: c);
    }
    expect(etatCanonique(fsA), avant);
  });

  test('EX-4. un import peut être annulé', () async {
    await departCommun();
    var fsA = await a.ouvrir();
    await payer(fsA, eleveParNom(fsA, 'ILUNGA'), 7000);
    final chemin = cheminExport();
    await fsA.exporterSauvegardeComplete(chemin);
    await fsA.clearLocalData();
    fsA = await a.ouvrir();
    await recuperer(fsA);
    final avantImport = etatCanonique(fsA);
    await fsA.importerSauvegardeComplete(chemin);
    expect(etatCanonique(fsA), isNot(avantImport));
    expect((await fsA.annulerDerniereRecuperation())['success'], isTrue);
    expect(etatCanonique(fsA), avantImport);
  });
  // =========================================================================
  // RP. REMPLACER LES DONNÉES DU SERVEUR (Paramètres > Avancé)
  // Cas réel : un ordinateur a envoyé au serveur les élèves d'une AUTRE
  // école ; le bon ordinateur remplace le serveur par sa liste.
  // =========================================================================
  Future<void> melangerDepuisA() async {
    final fsA = await a.ouvrir();
    for (var i = 0; i < 4; i++) {
      final e = Eleve(
        id: 'CSSF2026-$i',
        nom: 'AUTRE$i',
        postNom: 'X',
        prenom: 'Y',
        classe: '1ère',
        section: 'Primaire',
      );
      fsA.currentData.eleves.add(e);
      fsA.handlePayment(e, 'Septembre', 50000);
      await pause();
    }
    await fsA.saveData();
    expect((await sauvegarder(fsA))['success'], isTrue);
  }

  int elevesServeur() {
    var n = 0;
    for (final y in (serveur.ecoles[kCode.toLowerCase()]!['history'] as Map)
        .values) {
      n += ((y as Map)['eleves'] as List).length;
    }
    return n;
  }

  test('RP-1. le bon ordinateur remplace le serveur : plus aucun élève de '
      "l'autre école, ses propres paiements gardés", () async {
    await departCommun();
    await melangerDepuisA();
    expect(elevesServeur(), 8);

    final fsB = await b.ouvrir();
    await payer(fsB, eleveParNom(fsB, 'KABILA'), 3000);

    final apercu = await avecServeur(
            () => fsB.resumeServeurPourRemplacement(kCode, kMdp));
    expect(apercu['success'], isTrue);
    expect((apercu['resume'] as Map)['eleves'], 8);
    expect(elevesServeur(), 8, reason: "l'aperçu ne modifie rien");

    final r =
    await avecServeur(() => fsB.remplacerDonneesServeur(kCode, kMdp));
    expect(r['success'], isTrue, reason: '$r');
    expect(elevesServeur(), 4);
    final ids = [
      for (final y in (serveur.ecoles[kCode.toLowerCase()]!['history'] as Map)
          .values)
        for (final e in ((y as Map)['eleves'] as List)) (e as Map)['id']
    ];
    expect(ids.where((i) => '$i'.startsWith('CSSF')), isEmpty);

    // B continue ensuite normalement, sans récupérer le mélange.
    await payer(fsB, eleveParNom(fsB, 'MUKENDI'), 2000);
    expect((await synchroniser(fsB))['success'], isTrue);
    expect(fsB.currentData.eleves.length, 4);
    expect(elevesServeur(), 4);
    expect(totalArgent(fsB), 5000);
  });

  test('RP-2. remplacement refusé : mauvais mot de passe, données d\'une '
      'autre école, ordinateur vide — serveur inchangé', () async {
    await departCommun();
    final fsB = await b.ouvrir();
    final avant = serveur.nbBackups;

    expect((await avecServeur(
            () => fsB.remplacerDonneesServeur(kCode, 'faux')))['success'],
        isFalse);
    expect((await avecServeur(
            () => fsB.remplacerDonneesServeur('AUTREECOLE', kMdp)))['success'],
        isFalse);
    final vide = FraisScolaires()..schoolCode = kCode;
    expect((await avecServeur(
            () => vide.remplacerDonneesServeur(kCode, kMdp)))['success'],
        isFalse);
    expect(elevesServeur(), 4);
    expect(serveur.nbBackups, avant);
  });

  test("RP-3. sans le bouton, une sauvegarde normale du bon ordinateur "
      "reprend le mélange (d'où le bouton)", () async {
    await departCommun();
    await melangerDepuisA();
    final fsB = await b.ouvrir();
    expect((await sauvegarder(fsB))['success'], isTrue);
    expect(fsB.currentData.eleves.length, 8);
  });

  test("RP-4. nettoyage du serveur par archivage : l'ordinateur mélangé se "
      "nettoie à la synchronisation et garde ses nouveaux paiements",
      () async {
    await departCommun();
    await melangerDepuisA();
    // L'ordinateur de l'école récupère le mélange…
    var fsB = await b.ouvrir();
    expect((await synchroniser(fsB))['success'], isTrue);
    expect(fsB.currentData.eleves.length, 8);
    // … puis encaisse un vrai paiement, pas encore envoyé.
    await payer(fsB, eleveParNom(fsB, 'KABILA'), 7000);

    // Nettoyage côté serveur : élèves CSSF déplacés dans l'archive.
    final serv = serveur.ecoles[kCode.toLowerCase()]!;
    final arch = ((serv['elevesSupprimesData'] ??= {'eleves': []}) as Map);
    final la = (arch['eleves'] ??= []) as List;
    for (final y in (serv['history'] as Map).values) {
      final el = (y as Map)['eleves'] as List;
      la.addAll(el.where((e) => '${(e as Map)['id']}'.startsWith('CSSF')));
      el.removeWhere((e) => '${(e as Map)['id']}'.startsWith('CSSF'));
    }
    serv['_revision'] = (serv['_revision'] as int) + 1;
    expect(elevesServeur(), 4);

    fsB = await b.ouvrir();
    final r = await synchroniser(fsB);
    // L'alarme « chiffres anormaux » s'affiche (baisse voulue) : rien
    // n'est envoyé, mais cet ordinateur est déjà nettoyé.
    expect(r['code'], 'ANOMALIE_FUSION');
    expect(fsB.currentData.eleves.length, 4);
    expect(totalArgent(fsB), 7000);
    // « Garder (je vérifie) », puis « Sauvegarder ».
    fsB = await b.ouvrir();
    expect(fsB.currentData.eleves.length, 4);
    final r2 = await sauvegarder(fsB);
    expect(r2['success'], isTrue, reason: '$r2');
    expect(fsB.currentData.eleves.length, 4);
    expect(totalArgent(fsB), 7000);
    expect(fsB.currentData.eleves.where((e) => e.id.startsWith('CSSF')),
        isEmpty);
    expect(elevesServeur(), 4);
    // L'ordinateur A (celui qui a causé le mélange) se nettoie aussi.
    var fsA = await a.ouvrir();
    expect((await synchroniser(fsA))['code'], 'ANOMALIE_FUSION');
    fsA = await a.ouvrir();
    expect(fsA.currentData.eleves.length, 4);
    expect((await sauvegarder(fsA))['success'], isTrue);
    expect(fsA.currentData.eleves.length, 4);
    expect(elevesServeur(), 4);
    expect(totalArgent(fsA), 7000);
    // Plus tard, B synchronise normalement : rien ne revient.
    fsB = await b.ouvrir();
    expect((await synchroniser(fsB))['success'], isTrue);
    expect(fsB.currentData.eleves.length, 4);
    expect(elevesServeur(), 4);
  });

  // =========================================================================
  // AE. DEUX ÉCOLES NE SE MÉLANGENT PLUS (cas réel COMPLEXE / Saint Fabien)
  // =========================================================================
  void ajouterAutreEcole(FraisScolaires fs, int n) {
    for (var i = 0; i < n; i++) {
      final e = Eleve(
        id: 'CSSF2026-$i',
        nom: 'AUTRE$i',
        postNom: 'X',
        prenom: 'Y',
        classe: '1ère',
        section: 'Primaire',
      );
      fs.currentData.eleves.add(e);
      fs.handlePayment(e, 'Septembre', 50000);
    }
  }

  test("AE-1. données d'une autre école sur cet ordinateur : récupérer, "
      'sauvegarder et synchroniser refusés, serveur inchangé', () async {
    await departCommun();
    final fsB = await b.ouvrir();
    fsB.schoolCode = 'SAINTFABIEN';
    final avant = serveur.nbBackups;
    for (final r in [
      await sauvegarder(fsB),
      await recuperer(fsB),
      await synchroniser(fsB),
    ]) {
      expect(r['success'], isFalse);
      expect(r['code'], 'AUTRE_ECOLE');
    }
    expect(serveur.nbBackups, avant);
    expect(elevesServeur(), 4);
    expect(fsB.currentData.eleves.length, 4, reason: 'rien récupéré');
  });

  test("AE-2. les élèves d'une autre école déjà sous ce code : la "
      "récupération / synchronisation s'arrête AVANT d'envoyer", () async {
    await departCommun();
    final fsA = await a.ouvrir();
    ajouterAutreEcole(fsA, 60);
    await fsA.saveData();
    // Un autre ordinateur sauvegarde : A devra fusionner.
    final fsB = await b.ouvrir();
    await payer(fsB, eleveParNom(fsB, 'KABILA'), 1000);
    expect((await synchroniser(fsB))['success'], isTrue);
    final avant = serveur.nbBackups;

    final r = await synchroniser(await a.ouvrir());
    expect(r['code'], 'ANOMALIE_FUSION');
    expect((r['anomalies'] as List).map((x) => x['message']).join(),
        contains('Hausse importante'));
    expect(serveur.nbBackups, avant, reason: 'rien envoyé');
    expect(elevesServeur(), 4);
  });

  test('AE-3. forte hausse sans fusion : sauvegarde bloquée, puis permise '
      'une seule fois après confirmation', () async {
    await departCommun();
    var fsA = await a.ouvrir();
    ajouterAutreEcole(fsA, 60);
    await fsA.saveData();
    final avant = serveur.nbBackups;

    var r = await sauvegarder(fsA);
    expect(r['code'], 'HAUSSE_ANORMALE');
    expect(r['bloquant'], isTrue);
    expect(serveur.nbBackups, avant, reason: 'rien envoyé');
    r = await synchroniser(await a.ouvrir());
    expect(r['code'], isIn(['HAUSSE_ANORMALE', 'ANOMALIE_FUSION']));
    expect(serveur.nbBackups, avant, reason: 'rien envoyé');

    // Inscriptions réelles : l'utilisateur confirme, la sauvegarde passe.
    fsA = await a.ouvrir();
    fsA.autoriserHausseEleves();
    r = await sauvegarder(fsA);
    expect(r['success'], isTrue, reason: '$r');
    expect(elevesServeur(), 64);

    // La confirmation ne vaut qu'une fois.
    for (var i = 0; i < 70; i++) {
      fsA.currentData.eleves.add(Eleve(
          id: 'NV$i', nom: 'NOUVEAU$i', postNom: 'Z', prenom: 'W',
          classe: '1ère', section: 'Primaire'));
    }
    await fsA.saveData();
    expect((await sauvegarder(fsA))['code'], 'HAUSSE_ANORMALE');
  });

  test('AE-4. hausse normale (quelques inscriptions) : aucune alarme',
      () async {
    await departCommun();
    final fsA = await a.ouvrir();
    ajouterAutreEcole(fsA, 10);
    await fsA.saveData();
    expect((await sauvegarder(fsA))['success'], isTrue);
    expect((await synchroniser(await b.ouvrir()))['success'], isTrue);
  });

  test("RT-1. élèves retirés : l'argent de l'autre école ne reste plus "
      'dans les totaux (archive comprise), sur tous les ordinateurs',
      () async {
    await departCommun();
    await melangerDepuisA();
    var fsB = await b.ouvrir();
    expect((await synchroniser(fsB))['success'], isTrue);
    await payer(fsB, eleveParNom(fsB, 'KABILA'), 7000);

    // 1er nettoyage (archive) : le total affiché reste faux (cas réel).
    final serv = serveur.ecoles[kCode.toLowerCase()]!;
    final la = (((serv['elevesSupprimesData'] ??= {'eleves': []}) as Map)
        ['eleves'] ??= []) as List;
    final idsAutre = <String>[];
    for (final y in (serv['history'] as Map).values) {
      final el = (y as Map)['eleves'] as List;
      for (final e in el) {
        if ('${(e as Map)['id']}'.startsWith('CSSF')) {
          la.add(e);
          idsAutre.add('${e['id']}');
        }
      }
      el.removeWhere((e) => '${(e as Map)['id']}'.startsWith('CSSF'));
    }
    serv['_revision'] = (serv['_revision'] as int) + 1;
    fsB = await b.ouvrir();
    await synchroniser(fsB); // alarme : « Garder »
    fsB = await b.ouvrir();
    expect((await sauvegarder(fsB))['success'], isTrue);
    expect(fsB.currentData.eleves.length, 4);
    expect(fsB.getYearTotalCollected(), greaterThan(7000),
        reason: "l'archive compte encore l'argent de l'autre école");

    // 2e nettoyage : liste des élèves retirés, archive vidée.
    final serv2 = serveur.ecoles[kCode.toLowerCase()]!;
    final la2 = (serv2['elevesSupprimesData'] as Map)['eleves'] as List;
    expect(la2.where((e) => '${(e as Map)['id']}'.startsWith('CSSF')),
        isNotEmpty);
    la2.removeWhere((e) => idsAutre.contains('${(e as Map)['id']}'));
    serv2['elevesRetiresIds'] = idsAutre;
    serv2['_revision'] = (serv2['_revision'] as int) + 1;

    fsB = await b.ouvrir();
    final r = await synchroniser(fsB);
    expect(r['success'], isTrue, reason: '$r');
    expect(fsB.getYearTotalCollected(), 7000);
    expect(fsB.elevesSupprimesData.eleves
        .where((e) => e.id.startsWith('CSSF')), isEmpty);
    expect(totalArgent(fsB), 7000);
    // Le serveur ne reçoit plus l'archive de l'autre école.
    expect(((serveur.ecoles[kCode.toLowerCase()]!['elevesSupprimesData']
                as Map)['eleves'] as List)
        .where((e) => '${(e as Map)['id']}'.startsWith('CSSF')), isEmpty);
    // Après redémarrage, toujours juste.
    fsB = await b.ouvrir();
    expect(fsB.getYearTotalCollected(), 7000);

    // L'ordinateur A (encore mélangé, sans archive) se nettoie aussi.
    var fsA = await a.ouvrir();
    final ra = await synchroniser(fsA);
    if (ra['code'] == 'ANOMALIE_FUSION') {
      fsA = await a.ouvrir();
      expect((await sauvegarder(fsA))['success'], isTrue);
    } else {
      expect(ra['success'], isTrue, reason: '$ra');
    }
    expect(fsA.currentData.eleves.length, 4);
    expect(fsA.getYearTotalCollected(), 7000);
    expect(elevesServeur(), 4);
  });


  // =========================================================================
  // DB — écran « Élèves en double » : l'utilisateur garde ce qu'il coche,
  // le reste est supprimé, une copie est gardée ; tout se synchronise.
  // =========================================================================
  test('DB-1. groupe à plusieurs matricules et matricule répété : nettoyé, '
      'paiement déplacé gardé après synchronisation, copie partout', () async {
    await departCommun();
    var fsA = await a.ouvrir();
    // De l'argent sur les autres élèves (le serveur refuse une baisse de
    // plus de 30 % de l'argent total).
    for (final n in ['MUKENDI', 'TSHIBANDA', 'ILUNGA']) {
      await payer(fsA, eleveParNom(fsA, n), 10000);
      await pause();
    }
    final k = eleveParNom(fsA, 'KABILA');
    await payer(fsA, k, 10000);
    await pause();
    // Fiche copiée (autre matricule) : copie du même paiement + un paiement
    // à elle ; et une copie exacte de la fiche (même matricule).
    final copie = Eleve(
        id: 'KA27CX1', nom: k.nom, postNom: k.postNom, prenom: k.prenom,
        classe: k.classe, section: k.section)
      ..transactions = [Map<String, dynamic>.from(k.transactions.first)]
      ..paid = Map<String, double>.from(k.paid);
    fsA.currentData.eleves.add(copie);
    await payer(fsA, copie, 4000);
    final memeId = Eleve.fromJson(k.toJson());
    fsA.currentData.eleves.add(memeId);
    await fsA.saveData();
    expect((await synchroniser(fsA))['success'], isTrue);
    var fsB = await b.ouvrir();
    expect((await synchroniser(fsB))['success'], isTrue);

    fsA = await a.ouvrir();
    final groupes = detecterGroupesDoublons(fsA.currentData.eleves);
    expect(groupes.length, 1);
    final g = groupes.single;
    expect(g.fiches.length, 3);
    expect(g.nbMatricules, 2);

    final garde = g.fiches.firstWhere((e) => e.id == k.id);
    final ficheCopie = g.fiches.firstWhere((e) => e.id == 'KA27CX1');
    final paiements = fsA.paiementsDuGroupe(g.fiches);
    // On garde : le paiement de 10000 de KABILA + le paiement de 4000 de la
    // copie. Tout le reste (copies) est supprimé.
    final choix = Map<PaiementDoublon, Eleve>.identity();
    for (final p in paiements) {
      if (identical(p.fiche, garde)) choix[p] = garde;
      if (identical(p.fiche, ficheCopie) && p.montant == 4000) choix[p] = garde;
    }
    expect(choix.length, 2);
    final err = await fsA.nettoyerGroupeDoublon(
      fiches: g.fiches,
      gardees: Set<Eleve>.identity()..add(garde),
      paiementsGardes: choix,
    );
    expect(err, isNull);
    expect(fsA.currentData.eleves.length, 4);
    expect(elevesNommes(fsA, 'KABILA').single.id, k.id);
    expect(totalArgent(fsA), 44000);
    expect(fsA.doublonsSupprimes.length, 1);
    final d = fsA.doublonsSupprimes.single;
    expect((d['fichesSupprimees'] as List).length, 2);
    expect((d['paiementsSupprimes'] as List).length, 2);
    expect((d['paiementsDeplaces'] as List).length, 1);
    // La copie n'est jamais comptée.
    expect(fsA.getYearTotalCollected(), 44000);

    // Synchronisation : rien ne revient, le paiement déplacé reste.
    final r1 = await synchroniser(fsA);
    expect(r1['success'], isTrue, reason: '$r1');
    expect(elevesNommes(fsA, 'KABILA').length, 1);
    expect(totalArgent(fsA), 44000);
    fsA = await a.ouvrir();
    expect(elevesNommes(fsA, 'KABILA').length, 1);
    expect(totalArgent(fsA), 44000);
    expect(fsA.doublonsSupprimes.length, 1);

    fsB = await b.ouvrir();
    final rb = await synchroniser(fsB);
    if (rb['code'] == 'ANOMALIE_FUSION') {
      // Petite école de test : la baisse (5 → 4 fiches) déclenche l'alarme
      // « Chiffres anormaux ». L'école choisit « Garder » puis sauvegarde.
      fsB = await b.ouvrir();
      expect((await sauvegarder(fsB))['success'], isTrue);
    } else {
      expect(rb['success'], isTrue, reason: '$rb');
    }
    expect(elevesNommes(fsB, 'KABILA').length, 1);
    expect(elevesNommes(fsB, 'KABILA').single.id, k.id);
    expect(totalArgent(fsB), 44000);
    expect(fsB.getYearTotalCollected(), 44000);
    expect(fsB.doublonsSupprimes.length, 1);
    // Nouvelle synchronisation de A : toujours pareil.
    fsA = await a.ouvrir();
    expect((await synchroniser(fsA))['success'], isTrue);
    expect(elevesNommes(fsA, 'KABILA').length, 1);
    expect(totalArgent(fsA), 44000);
    expect(fsA.doublonsSupprimes.length, 1);
  });

  test('DB-2. deux fiches gardées, aucun paiement gardé : paiements '
      'supprimés, rien ne revient', () async {
    await departCommun();
    var fsA = await a.ouvrir();
    // De l'argent sur les autres élèves (le serveur refuse une baisse trop
    // forte de l'argent total).
    for (final n in ['KABILA', 'TSHIBANDA', 'ILUNGA']) {
      await payer(fsA, eleveParNom(fsA, n), 10000);
      await pause();
    }
    final k = eleveParNom(fsA, 'MUKENDI');
    await payer(fsA, k, 3000);
    final copie = Eleve(
        id: 'MU27CX2', nom: k.nom, postNom: k.postNom, prenom: k.prenom,
        classe: k.classe, section: k.section);
    fsA.currentData.eleves.add(copie);
    await pause();
    await payer(fsA, copie, 2000);
    expect((await synchroniser(fsA))['success'], isTrue);

    fsA = await a.ouvrir();
    final g = detecterGroupesDoublons(fsA.currentData.eleves).single;
    final err = await fsA.nettoyerGroupeDoublon(
      fiches: g.fiches,
      gardees: Set<Eleve>.identity()..addAll(g.fiches),
      paiementsGardes: Map<PaiementDoublon, Eleve>.identity(),
    );
    expect(err, isNull);
    expect(elevesNommes(fsA, 'MUKENDI').length, 2);
    expect(totalArgent(fsA), 30000);
    expect(totalPaid(fsA), 30000);
    final rr = await synchroniser(fsA);
    expect(rr['success'], isTrue, reason: '$rr');
    expect(totalArgent(fsA), 30000);
    var fsB = await b.ouvrir();
    final rb = await synchroniser(fsB);
    if (rb['code'] == 'ANOMALIE_FUSION') {
      fsB = await b.ouvrir();
      expect((await sauvegarder(fsB))['success'], isTrue);
    } else {
      expect(rb['success'], isTrue, reason: '$rb');
    }
    expect(totalArgent(fsB), 30000);
    expect(elevesNommes(fsB, 'MUKENDI').length, 2);
    expect(elevesNommes(fsB, 'MUKENDI').every((e) => e.transactions.isEmpty),
        isTrue);
    expect(fsB.doublonsSupprimes.length, 1);
  });

  test('DB-3. refus : aucune fiche gardée', () async {
    await departCommun();
    final fsA = await a.ouvrir();
    final k = eleveParNom(fsA, 'KABILA');
    fsA.currentData.eleves.add(Eleve.fromJson(k.toJson()));
    final g = detecterGroupesDoublons(fsA.currentData.eleves).single;
    final err = await fsA.nettoyerGroupeDoublon(
      fiches: g.fiches,
      gardees: Set<Eleve>.identity(),
      paiementsGardes: Map<PaiementDoublon, Eleve>.identity(),
    );
    expect(err, isNotNull);
    expect(fsA.currentData.eleves.length, 5);
    expect(fsA.doublonsSupprimes, isEmpty);
  });

  test('DS-1. ordinateur mélangé : se déconnecter sans sauvegarder ne touche '
      'pas le serveur ; à la reconnexion il reprend les bons chiffres',
      () async {
    await departCommun();
    var fsA = await a.ouvrir();
    await payer(fsA, eleveParNom(fsA, 'KABILA'), 10000);
    expect((await synchroniser(fsA))['success'], isTrue);
    final revAvant = serveur.ecoles[kCode.toLowerCase()]!['_revision'];

    // B contient des élèves d'une autre école (jamais envoyés).
    var fsB = await b.ouvrir();
    expect((await recuperer(fsB))['success'], isTrue);
    for (var i = 0; i < 6; i++) {
      final e = Eleve(id: 'CSSF$i', nom: 'AUTRE$i', postNom: 'X',
          prenom: 'Y', classe: '1ère', section: 'Primaire');
      fsB.currentData.eleves.add(e);
      fsB.handlePayment(e, 'Septembre', 5000);
    }
    await fsB.saveData();
    expect(fsB.currentData.eleves.length, 10);

    // « Se déconnecter sans sauvegarder » = clearLocalData sans backup.
    final nbBackups = serveur.nbBackups;
    await fsB.clearLocalData();
    expect(serveur.nbBackups, nbBackups);
    expect(serveur.ecoles[kCode.toLowerCase()]!['_revision'], revAvant);

    // Reconnexion : reprend exactement le serveur.
    fsB = await b.ouvrir();
    expect(fsB.currentData.eleves, isEmpty);
    expect((await recuperer(fsB))['success'], isTrue);
    expect(fsB.currentData.eleves.length, 4);
    expect(totalArgent(fsB), 10000);
    expect(fsB.getYearTotalCollected(), 10000);
    expect((await synchroniser(fsB))['success'], isTrue);
    expect(fsB.currentData.eleves.length, 4);
    fsA = await a.ouvrir();
    expect((await synchroniser(fsA))['success'], isTrue);
    expect(fsA.currentData.eleves.length, 4);
    expect(totalArgent(fsA), 10000);
  });
}
