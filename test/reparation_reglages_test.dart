import 'dart:convert';
import 'dart:io';

import 'package:c_schollapp/services/reparation_reglages.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory dir;
  File f(String nom) => File('${dir.path}/$nom');
  Map<String, dynamic> lire(String nom) =>
      json.decode(f(nom).readAsStringSync()) as Map<String, dynamic>;
  List<String> abimes() => dir
      .listSync()
      .map((e) => e.uri.pathSegments.last)
      .where((n) => n.startsWith('shared_preferences.abime_'))
      .toList();

  const session = {
    'flutter.schoolCode': 'CSA2025',
    'flutter.backupPassword': 'secret',
  };

  setUp(() => dir = Directory.systemTemp.createTempSync('reglages_'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('fichier sain : inchangé et copie de secours faite', () async {
    f('shared_preferences.json').writeAsStringSync(json.encode(session));
    await ReparationReglages.verifierDossier(dir);
    expect(lire('shared_preferences.json'), session);
    expect(lire('shared_preferences.secours.json'), session);
    expect(abimes(), isEmpty);
  });

  test('caractères nuls (coupure de courant) : réparé, session gardée',
      () async {
    f('shared_preferences.json').writeAsBytesSync(
        [...utf8.encode(json.encode(session)), 0, 0, 0, 0]);
    await ReparationReglages.verifierDossier(dir);
    expect(lire('shared_preferences.json'), session);
    expect(abimes(), hasLength(1));
  });

  test('fichier uniquement nul : copie de secours reprise', () async {
    f('shared_preferences.secours.json')
        .writeAsStringSync(json.encode(session));
    f('shared_preferences.json').writeAsBytesSync(List.filled(500, 0));
    await ReparationReglages.verifierDossier(dir);
    expect(lire('shared_preferences.json'), session);
    expect(abimes(), hasLength(1));
  });

  test('fichier coupé au milieu sans secours : réglages vides', () async {
    f('shared_preferences.json').writeAsStringSync('{"flutter.schoolCo');
    await ReparationReglages.verifierDossier(dir);
    expect(lire('shared_preferences.json'), isEmpty);
    expect(abimes(), hasLength(1));
  });

  test('fichier vide : la copie de secours n\'est pas écrasée', () async {
    f('shared_preferences.secours.json')
        .writeAsStringSync(json.encode(session));
    f('shared_preferences.json').writeAsStringSync('');
    await ReparationReglages.verifierDossier(dir);
    expect(lire('shared_preferences.json'), session);
    expect(lire('shared_preferences.secours.json'), session);
  });

  test('fichier absent : rien créé sans secours', () async {
    await ReparationReglages.verifierDossier(dir);
    expect(f('shared_preferences.json').existsSync(), isFalse);
  });
}
