import 'dart:convert';
import 'dart:io';

import 'package:c_schollapp/services/examens/examen.dart';
import 'package:c_schollapp/services/examens/examen_pdf.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('examen reçu du serveur -> PDF', (tester) async {
    final dossier = Platform.environment['SORTIE']!;
    final e = Examen.fromJson(
        jsonDecode(File('$dossier/recu.json').readAsStringSync()));
    await tester.runAsync(() async {
      final bytes = await ExamenPdf.genererPlusieurs([e, e]);
      File('$dossier/ecole.pdf').writeAsBytesSync(bytes);
    });
    expect(e.enseignant, 'M. KALONJI');
    expect(e.blocs.length, 12);
  });
}
