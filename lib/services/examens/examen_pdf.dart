// ====================================================================
// 🖨️ PDF D'UN EXAMEN (A4, noir et blanc, l'élève répond sur la feuille)
// --------------------------------------------------------------------
// Fichier PARTAGÉ : la même copie existe dans l'application de l'école
// (c_schollapp/lib/services/examens/examen_pdf.dart).
// Polices attendues dans les assets : assets/fonts/Roboto-Regular.ttf et
// assets/fonts/Roboto-Bold.ttf.
// ====================================================================

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'examen.dart';

class ExamenPdf {
  static pw.Font? _regular;
  static pw.Font? _bold;

  static Future<void> _chargerPolices() async {
    _regular ??= pw.Font.ttf(
      await rootBundle.load('assets/fonts/Roboto-Regular.ttf'),
    );
    _bold ??= pw.Font.ttf(
      await rootBundle.load('assets/fonts/Roboto-Bold.ttf'),
    );
  }

  /// PDF d'un seul examen.
  static Future<Uint8List> generer(Examen e) => genererPlusieurs([e]);

  /// Plusieurs examens dans un seul PDF (chacun commence sur une page).
  static Future<Uint8List> genererPlusieurs(List<Examen> examens) async {
    await _chargerPolices();
    final doc = pw.Document(
      title: examens.length == 1
          ? '${examens.first.matiere} - ${examens.first.classe}'
          : 'Examens',
      author: 'EduPay',
      creator: 'EduPay',
      theme: pw.ThemeData.withFont(
        base: _regular!,
        bold: _bold!,
        italic: _regular!,
        boldItalic: _bold!,
      ),
    );
    for (final e in examens) {
      doc.addPage(_ConstructeurPage(e, seul: examens.length == 1).page());
    }
    return doc.save();
  }
}

const double _cm = PdfPageFormat.cm;
const double _taille = 11; // taille du texte normal

class _ConstructeurPage {
  final Examen e;
  // Plusieurs examens dans un même PDF : la numérotation des pages serait
  // celle du fichier entier, on ne l'affiche donc pas.
  final bool seul;
  final Map<String, pw.MemoryImage> _imagesFormules = {};
  final Map<String, pw.MemoryImage> _images = {};

  _ConstructeurPage(this.e, {this.seul = true}) {
    e.formules.forEach((latex, f) {
      try {
        _imagesFormules[latex] = pw.MemoryImage(base64Decode(f.png));
      } catch (_) {}
    });
    e.images.forEach((id, b64) {
      try {
        _images[id] = pw.MemoryImage(base64Decode(b64));
      } catch (_) {}
    });
  }

  pw.MultiPage page() => pw.MultiPage(
    pageFormat: PdfPageFormat.a4,
    margin: const pw.EdgeInsets.fromLTRB(
      1.6 * _cm,
      1.3 * _cm,
      1.6 * _cm,
      1.2 * _cm,
    ),
    maxPages: 60,
    footer: _pied,
    build: (ctx) => [_entete(), pw.SizedBox(height: 8), ..._contenu()],
  );

  // ------------------------------------------------------------------
  // En-tête
  // ------------------------------------------------------------------
  pw.Widget _entete() {
    final petit = const pw.TextStyle(fontSize: 9.5);
    final gras = pw.TextStyle(fontSize: 9.5, fontWeight: pw.FontWeight.bold);
    pw.Widget champ(String l, String v) => pw.RichText(
      text: pw.TextSpan(
        children: [
          pw.TextSpan(text: '$l : ', style: petit),
          pw.TextSpan(
            text: v.isEmpty ? '....................' : v,
            style: gras,
          ),
        ],
      ),
    );

    final titre = e.titre.trim().isEmpty ? 'EXAMEN' : e.titre.trim();
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: [
        pw.Container(
          padding: const pw.EdgeInsets.all(7),
          decoration: pw.BoxDecoration(
            border: pw.Border.all(width: 1.2, color: PdfColors.black),
          ),
          child: pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Expanded(
                flex: 5,
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text(
                      e.ecole.trim().isEmpty
                          ? 'ÉCOLE : ................................'
                          : e.ecole.toUpperCase(),
                      style: pw.TextStyle(
                        fontSize: 12.5,
                        fontWeight: pw.FontWeight.bold,
                      ),
                    ),
                    pw.SizedBox(height: 3),
                    champ('Année scolaire', e.anneeScolaire),
                    champ('Enseignant', e.enseignant),
                    if (e.periode.trim().isNotEmpty)
                      champ('Période', e.periode),
                  ],
                ),
              ),
              pw.SizedBox(width: 8),
              pw.Expanded(
                flex: 4,
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    champ('Classe', e.classe),
                    champ('Matière', e.matiere),
                    champ('Date', e.dateExamen),
                    champ('Durée', e.duree),
                  ],
                ),
              ),
            ],
          ),
        ),
        pw.SizedBox(height: 8),
        pw.Center(
          child: pw.Text(
            titre.toUpperCase(),
            textAlign: pw.TextAlign.center,
            style: pw.TextStyle(fontSize: 15, fontWeight: pw.FontWeight.bold),
          ),
        ),
        pw.Center(
          child: pw.Text(
            e.matiere.toUpperCase(),
            style: pw.TextStyle(
              fontSize: 11.5,
              fontWeight: pw.FontWeight.bold,
              letterSpacing: 1,
            ),
          ),
        ),
        pw.SizedBox(height: 8),
        pw.Row(
          children: [
            pw.Expanded(
              child: pw.Text(
                'Nom et post-nom de l\'élève : ......................................................................',
                style: const pw.TextStyle(fontSize: 10.5),
              ),
            ),
            pw.Container(
              padding: const pw.EdgeInsets.symmetric(
                horizontal: 8,
                vertical: 4,
              ),
              decoration: pw.BoxDecoration(
                border: pw.Border.all(width: 1.2, color: PdfColors.black),
              ),
              child: pw.Text(
                'Note : ........ / ${formatPoints(e.noteFinale)}',
                style: pw.TextStyle(
                  fontSize: 10.5,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
            ),
          ],
        ),
        if (e.consignes.trim().isNotEmpty) ...[
          pw.SizedBox(height: 7),
          pw.Container(
            width: double.infinity,
            padding: const pw.EdgeInsets.all(6),
            decoration: pw.BoxDecoration(
              border: pw.Border.all(width: 0.6, color: PdfColors.black),
            ),
            child: _texteRiche(
              'Consignes : ${e.consignes.trim()}',
              taille: 10,
              italique: true,
            ),
          ),
        ],
      ],
    );
  }

  pw.Widget _pied(pw.Context ctx) => pw.Container(
    margin: const pw.EdgeInsets.only(top: 6),
    child: pw.Row(
      mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
      children: [
        pw.Text(
          '${e.matiere} — ${e.classe}',
          style: const pw.TextStyle(fontSize: 8),
        ),
        pw.Text(
          'EduPay',
          style: pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold),
        ),
        pw.Text(
          seul ? 'Page ${ctx.pageNumber} / ${ctx.pagesCount}' : '',
          style: const pw.TextStyle(fontSize: 8),
        ),
      ],
    ),
  );

  // ------------------------------------------------------------------
  // Contenu
  // ------------------------------------------------------------------
  List<pw.Widget> _contenu() {
    final out = <pw.Widget>[];
    var numero = 0;
    pw.Widget? titreEnAttente;
    for (final b in e.blocs) {
      if (b.numerote) numero++;
      final w = _bloc(b, numero);
      if (w.isEmpty) continue;
      if (b.type == TypeBloc.section) {
        if (titreEnAttente != null) out.add(titreEnAttente);
        titreEnAttente = w.first;
        continue;
      }
      if (titreEnAttente != null) {
        // le titre de partie reste sur la même page que ce qui le suit
        w[0] = pw.Stack(
          children: [
            pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.stretch,
              children: [titreEnAttente, w[0]],
            ),
          ],
        );
        titreEnAttente = null;
      }
      out.addAll(w);
    }
    if (titreEnAttente != null) out.add(titreEnAttente);
    return out;
  }

  pw.Widget _titreQuestion(Bloc b, int numero) {
    final pts = b.points > 0
        ? ' (${formatPoints(b.points)} pt${b.points > 1 ? 's' : ''})'
        : '';
    return pw.Padding(
      padding: const pw.EdgeInsets.only(top: 9, bottom: 3),
      child: pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.SizedBox(
            width: 0.75 * _cm,
            child: pw.Text(
              '$numero.',
              style: pw.TextStyle(
                fontSize: _taille,
                fontWeight: pw.FontWeight.bold,
              ),
            ),
          ),
          pw.Expanded(child: _texteRiche(b.texte, gras: true)),
          if (pts.isNotEmpty)
            pw.Text(
              pts,
              style: pw.TextStyle(
                fontSize: 9.5,
                fontStyle: pw.FontStyle.italic,
              ),
            ),
        ],
      ),
    );
  }

  List<pw.Widget> _bloc(Bloc b, int numero) {
    switch (b.type) {
      case TypeBloc.section:
        return [
          pw.Padding(
            padding: const pw.EdgeInsets.only(top: 12, bottom: 2),
            child: pw.Container(
              width: double.infinity,
              padding: const pw.EdgeInsets.symmetric(
                horizontal: 6,
                vertical: 3,
              ),
              decoration: pw.BoxDecoration(
                border: pw.Border.all(width: 1, color: PdfColors.black),
              ),
              child: _texteRiche(
                b.texte.toUpperCase(),
                gras: true,
                taille: 11.5,
              ),
            ),
          ),
        ];
      case TypeBloc.texte:
        return [
          pw.Padding(
            padding: const pw.EdgeInsets.only(top: 7, bottom: 2),
            child: _texteRiche(b.texte, justifie: true),
          ),
        ];
      case TypeBloc.question:
        return [_titreQuestion(b, numero), ..._espaceReponse(b)];
      case TypeBloc.qcm:
        return [
          _titreQuestion(b, numero),
          if (b.plusieursReponses)
            pw.Padding(
              padding: const pw.EdgeInsets.only(left: 0.75 * _cm, bottom: 2),
              child: pw.Text(
                '(Plusieurs réponses possibles)',
                style: pw.TextStyle(
                  fontSize: 9,
                  fontStyle: pw.FontStyle.italic,
                ),
              ),
            ),
          ..._choix(b.choix),
        ];
      case TypeBloc.vraiFaux:
        return [_titreQuestion(b, numero), _vraiFaux(b)];
      case TypeBloc.relier:
        return [_titreQuestion(b, numero), _relier(b)];
      case TypeBloc.trous:
        return [
          _titreQuestion(b, numero),
          ...b.choix
              .where((l) => l.trim().isNotEmpty)
              .map(
                (l) => pw.Padding(
                  padding: const pw.EdgeInsets.only(
                    left: 0.75 * _cm,
                    top: 3,
                    bottom: 3,
                  ),
                  child: _texteRiche(_trous(l), hauteurLigne: 1.6),
                ),
              ),
        ];
      case TypeBloc.tableau:
        return [_titreQuestion(b, numero), _tableau(b)];
      case TypeBloc.image:
        return _image(b, numero);
      default:
        return [];
    }
  }

  static String _trous(String l) => l.replaceAllMapped(
    RegExp(r'\.{3,}|_{3,}|…+'),
    (_) => ' .................................. ',
  );

  // ------------------------------------------------------------------
  // Espaces de réponse
  // ------------------------------------------------------------------
  List<pw.Widget> _espaceReponse(Bloc b) {
    switch (b.reponse) {
      case TypeReponse.lignes:
        return List.generate(
          b.nbLignes.clamp(0, 40),
          (_) => pw.Container(
            height: 0.85 * _cm,
            margin: const pw.EdgeInsets.only(left: 0.75 * _cm),
            decoration: const pw.BoxDecoration(
              border: pw.Border(
                bottom: pw.BorderSide(
                  width: 0.5,
                  color: PdfColors.grey600,
                  style: pw.BorderStyle.dotted,
                ),
              ),
            ),
          ),
        );
      case TypeReponse.cadre:
      case TypeReponse.quadrillage:
        final h = b.hauteurCm.clamp(1, 22) * _cm;
        return [
          pw.Container(
            height: h,
            width: double.infinity,
            margin: const pw.EdgeInsets.only(left: 0.75 * _cm, top: 3),
            decoration: pw.BoxDecoration(
              border: pw.Border.all(width: 0.8, color: PdfColors.black),
            ),
            child: b.reponse == TypeReponse.quadrillage
                ? pw.CustomPaint(
                    painter: (canvas, size) {
                      const pas = 0.5 * _cm;
                      canvas
                        ..setStrokeColor(PdfColors.grey400)
                        ..setLineWidth(0.3);
                      for (var x = pas; x < size.x; x += pas) {
                        canvas
                          ..moveTo(x, 0)
                          ..lineTo(x, size.y);
                      }
                      for (var y = pas; y < size.y; y += pas) {
                        canvas
                          ..moveTo(0, y)
                          ..lineTo(size.x, y);
                      }
                      canvas.strokePath();
                    },
                  )
                : null,
          ),
        ];
      default:
        return [];
    }
  }

  pw.Widget _case() => pw.Container(
    width: 9,
    height: 9,
    margin: const pw.EdgeInsets.only(right: 5, top: 1.5),
    decoration: pw.BoxDecoration(
      border: pw.Border.all(width: 0.8, color: PdfColors.black),
    ),
  );

  List<pw.Widget> _choix(List<String> choix) {
    const lettres = 'abcdefghijklmnopqrstuvwxyz';
    final valides = choix.where((c) => c.trim().isNotEmpty).toList();
    final courts = valides.every((c) => c.length <= 22) && valides.length <= 4;
    final items = <pw.Widget>[];
    for (var i = 0; i < valides.length; i++) {
      items.add(
        pw.Row(
          mainAxisSize: courts ? pw.MainAxisSize.min : pw.MainAxisSize.max,
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            _case(),
            pw.Text(
              '${lettres[i % 26]}) ',
              style: pw.TextStyle(
                fontSize: _taille,
                fontWeight: pw.FontWeight.bold,
              ),
            ),
            if (courts)
              _texteRiche(valides[i])
            else
              pw.Expanded(child: _texteRiche(valides[i])),
          ],
        ),
      );
    }
    if (courts) {
      return [
        pw.Padding(
          padding: const pw.EdgeInsets.only(left: 0.75 * _cm, top: 2),
          child: pw.Wrap(spacing: 24, runSpacing: 4, children: items),
        ),
      ];
    }
    return items
        .map(
          (w) => pw.Padding(
            padding: const pw.EdgeInsets.only(left: 0.75 * _cm, top: 3),
            child: w,
          ),
        )
        .toList();
  }

  pw.Widget _vraiFaux(Bloc b) {
    final lignes = b.choix.where((c) => c.trim().isNotEmpty).toList();
    pw.Widget cell(pw.Widget c, {bool centre = false}) => pw.Padding(
      padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 4),
      child: centre ? pw.Center(child: c) : c,
    );
    return pw.Padding(
      padding: const pw.EdgeInsets.only(left: 0.75 * _cm, top: 3),
      child: pw.Table(
        border: pw.TableBorder.all(width: 0.6, color: PdfColors.black),
        columnWidths: const {
          0: pw.FlexColumnWidth(),
          1: pw.FixedColumnWidth(1.4 * _cm),
          2: pw.FixedColumnWidth(1.4 * _cm),
        },
        children: [
          pw.TableRow(
            children: [
              cell(
                pw.Text(
                  'Affirmation',
                  style: pw.TextStyle(fontWeight: pw.FontWeight.bold),
                ),
              ),
              cell(
                pw.Text(
                  'Vrai',
                  style: pw.TextStyle(fontWeight: pw.FontWeight.bold),
                ),
                centre: true,
              ),
              cell(
                pw.Text(
                  'Faux',
                  style: pw.TextStyle(fontWeight: pw.FontWeight.bold),
                ),
                centre: true,
              ),
            ],
          ),
          for (final l in lignes)
            pw.TableRow(
              children: [
                cell(_texteRiche(l)),
                cell(_case(), centre: true),
                cell(_case(), centre: true),
              ],
            ),
        ],
      ),
    );
  }

  pw.Widget _relier(Bloc b) {
    final g = b.gauche.where((c) => c.trim().isNotEmpty).toList();
    final d = b.droite.where((c) => c.trim().isNotEmpty).toList();
    final n = g.length > d.length ? g.length : d.length;
    pw.Widget point() => pw.Container(
      width: 5,
      height: 5,
      decoration: const pw.BoxDecoration(
        color: PdfColors.black,
        shape: pw.BoxShape.circle,
      ),
    );
    return pw.Padding(
      padding: const pw.EdgeInsets.only(left: 0.75 * _cm, top: 3),
      child: pw.Column(
        children: List.generate(n, (i) {
          return pw.Padding(
            padding: const pw.EdgeInsets.symmetric(vertical: 5),
            child: pw.Row(
              children: [
                pw.Expanded(
                  flex: 5,
                  child: i < g.length
                      ? pw.Row(
                          children: [
                            pw.Expanded(
                              child: pw.Align(
                                alignment: pw.Alignment.centerRight,
                                child: _texteRiche(g[i]),
                              ),
                            ),
                            pw.SizedBox(width: 5),
                            point(),
                          ],
                        )
                      : pw.SizedBox(),
                ),
                pw.Expanded(flex: 3, child: pw.SizedBox()),
                pw.Expanded(
                  flex: 5,
                  child: i < d.length
                      ? pw.Row(
                          children: [
                            point(),
                            pw.SizedBox(width: 5),
                            pw.Expanded(child: _texteRiche(d[i])),
                          ],
                        )
                      : pw.SizedBox(),
                ),
              ],
            ),
          );
        }),
      ),
    );
  }

  pw.Widget _tableau(Bloc b) {
    if (b.cellules.isEmpty) return pw.SizedBox();
    final nbCol = b.cellules
        .map((r) => r.length)
        .reduce((a, c) => a > c ? a : c);
    return pw.Padding(
      padding: const pw.EdgeInsets.only(left: 0.75 * _cm, top: 3),
      child: pw.Table(
        border: pw.TableBorder.all(width: 0.7, color: PdfColors.black),
        children: [
          for (var r = 0; r < b.cellules.length; r++)
            pw.TableRow(
              children: List.generate(nbCol, (c) {
                final t = c < b.cellules[r].length ? b.cellules[r][c] : '';
                return pw.Container(
                  constraints: const pw.BoxConstraints(minHeight: 0.85 * _cm),
                  padding: const pw.EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 4,
                  ),
                  alignment: pw.Alignment.centerLeft,
                  child: _texteRiche(t, gras: b.entete && r == 0),
                );
              }),
            ),
        ],
      ),
    );
  }

  List<pw.Widget> _image(Bloc b, int numero) {
    final img = _images[b.imageId];
    final largeur =
        const {
          'petite': 5.5 * _cm,
          'moyenne': 9.5 * _cm,
          'grande': 14 * _cm,
          'pleine': 17.5 * _cm,
        }[b.taille] ??
        9.5 * _cm;
    // Une pile (Stack) n'est jamais coupée entre deux pages : le titre
    // reste avec son image.
    return [
      pw.Stack(
        children: [
          pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.stretch,
            children: [
              if (b.numerote)
                _titreQuestion(b, numero)
              else
                pw.SizedBox(height: 6),
              if (img != null)
                pw.Center(
                  child: pw.Container(
                    constraints: pw.BoxConstraints(
                      maxWidth: largeur,
                      maxHeight: 17 * _cm,
                    ),
                    child: pw.Image(img, fit: pw.BoxFit.contain),
                  ),
                ),
            ],
          ),
        ],
      ),
      ..._espaceReponse(b),
    ];
  }

  // ------------------------------------------------------------------
  // Texte avec formules de maths
  // ------------------------------------------------------------------
  pw.Widget _texteRiche(
    String texte, {
    bool gras = false,
    bool italique = false,
    bool justifie = false,
    double taille = _taille,
    double hauteurLigne = 1.25,
  }) {
    final style = pw.TextStyle(
      fontSize: taille,
      fontWeight: gras ? pw.FontWeight.bold : pw.FontWeight.normal,
      fontStyle: italique ? pw.FontStyle.italic : pw.FontStyle.normal,
      lineSpacing: taille * (hauteurLigne - 1),
    );
    final segments = decouperMaths(texte);
    if (segments.every((s) => !s.maths)) {
      return pw.Text(
        texte,
        style: style,
        textAlign: justifie ? pw.TextAlign.justify : pw.TextAlign.left,
      );
    }
    final spans = <pw.InlineSpan>[];
    for (final s in segments) {
      if (!s.maths) {
        spans.add(pw.TextSpan(text: s.texte, style: style));
        continue;
      }
      final latex = s.texte.trim();
      final img = _imagesFormules[latex];
      final f = e.formules[latex];
      if (img == null || f == null || f.hauteur <= 0) {
        spans.add(pw.TextSpan(text: latex, style: style));
        continue;
      }
      // La formule a été dessinée en taille f.taillePolice : on la met à
      // l'échelle du texte.
      final echelle = taille / f.taillePolice;
      final h = f.hauteur * echelle;
      final w = f.largeur * echelle;
      spans.add(
        pw.WidgetSpan(
          baseline: -(h - taille) / 2 - taille * 0.22,
          child: pw.Padding(
            padding: const pw.EdgeInsets.symmetric(horizontal: 1.5),
            child: pw.Image(img, width: w, height: h),
          ),
        ),
      );
    }
    return pw.RichText(
      text: pw.TextSpan(children: spans, style: style),
      textAlign: justifie ? pw.TextAlign.justify : pw.TextAlign.left,
    );
  }
}
