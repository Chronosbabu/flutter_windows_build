// Envoi automatique des paiements (ParentSyncService ->
// /school/sync_student_payments) : coupé le 2026-11-24 (étape 1), réactivé
// le 2026-12-04 après la correction du serveur (étape 2).
// Aucun appel réseau réel : un faux client HTTP compte les requêtes.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:c_schollapp/frais_scolaires.dart';
import 'package:c_schollapp/models.dart';
import 'package:c_schollapp/services/parent_sync_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final String dir =
      Directory.systemTemp.createTempSync('parent_sync_coupure_').path;
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
          (MethodCall call) async => dir);

  test("l'envoi automatique est actif : le paiement part au serveur",
      () async {
    expect(ParentSyncService.envoiAutomatiqueActif, isTrue);

    SharedPreferences.setMockInitialValues({});

    final fs = FraisScolaires()..schoolCode = 'TESTECOLE';
    final e = Eleve(
        id: 'E1',
        nom: 'KABILA',
        postNom: '',
        prenom: '',
        classe: '1ère',
        section: 'Primaire');
    fs.currentData.eleves.add(e);
    fs.config.feesBySection['Primaire'] = 10000;

    final requetes = <http.Request>[];
    final client = MockClient((req) async {
      requetes.add(req);
      return http.Response('{"done":["E1"]}', 200);
    });

    await http.runWithClient(() async {
      final s = ParentSyncService.instance;
      await s.attach(fs, password: 'x');
      fs.handlePayment(e, 'Septembre', 5000);
      await s.markDirty(e);
      await s.flush();
      // Laisse passer un éventuel minuteur (anti-rebond 800 ms).
      await Future<void>.delayed(const Duration(milliseconds: 900));
      expect(s.stuckCount.value, 0);
    }, () => client);

    final syncs = requetes
        .where((r) => r.url.path == '/school/sync_student_payments')
        .toList();
    expect(syncs, isNotEmpty,
        reason: 'le paiement doit partir vers le serveur');
    final body = syncs.first.body;
    expect(body, contains('"school_code":"TESTECOLE"'));
    expect(body, contains('"password":"x"'));
    expect(body, contains('"id":"E1"'));
  });
}
