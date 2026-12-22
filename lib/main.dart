import 'dart:io';
import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:tflite_flutter/tflite_flutter.dart';
import 'deepfake.dart';

void main() => runApp(const MyApp());

class MyApp extends StatelessWidget {
  const MyApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Stéganalyse vidéo',
        theme: ThemeData(colorSchemeSeed: Colors.indigo, useMaterial3: true),
        home: const Accueil(),
      );
}

/// Vidéo non compressée .y4m : on garde uniquement le plan de luminosité (Y).
class Y4m {
  final int w, h;
  final List<Uint8List> images;
  Y4m(this.w, this.h, this.images);
}

Y4m lireY4m(Uint8List d, {int maxImages = 10}) {
  final fin = d.indexOf(10);
  if (fin < 0) throw 'Fichier invalide';
  final entete = String.fromCharCodes(d.sublist(0, fin));
  if (!entete.startsWith('YUV4MPEG2')) throw "Ce fichier n'est pas un .y4m";
  int w = 0, h = 0;
  double facteur = 1.5; // 4:2:0 par défaut
  for (final t in entete.split(' ')) {
    if (t.startsWith('W')) {
      w = int.parse(t.substring(1));
    } else if (t.startsWith('H')) {
      h = int.parse(t.substring(1));
    } else if (t.startsWith('Cmono')) {
      facteur = 1.0;
    } else if (t.startsWith('C444')) {
      facteur = 3.0;
    } else if (t.startsWith('C422')) {
      facteur = 2.0;
    }
  }
  if (w < 128 || h < 128) throw 'Vidéo trop petite (minimum 128×128)';
  final taille = w * h;
  final total = (taille * facteur).round();
  final debuts = <int>[];
  int pos = fin + 1;
  while (pos < d.length) {
    final f = d.indexOf(10, pos); // fin de la ligne "FRAME"
    if (f < 0) break;
    final debut = f + 1;
    if (debut + total > d.length) break;
    debuts.add(debut);
    pos = debut + total;
  }
  if (debuts.isEmpty) throw 'Aucune image trouvée';
  final pas = debuts.length > maxImages ? debuts.length ~/ maxImages : 1;
  final images = <Uint8List>[];
  for (int i = 0; i < debuts.length && images.length < maxImages; i += pas) {
    images.add(Uint8List.sublistView(d, debuts[i], debuts[i] + taille));
  }
  return Y4m(w, h, images);
}

/// Score moyen (0 = saine, 1 = message caché) sur des morceaux de 128×128.
double noter(Interpreter it, Y4m v, {int maxMorceaux = 200}) {
  double somme = 0;
  int n = 0;
  final sortie = List.generate(1, (_) => List.filled(1, 0.0));
  for (final y in v.images) {
    for (int top = 0; top + 128 <= v.h; top += 128) {
      for (int left = 0; left + 128 <= v.w; left += 128) {
        if (n >= maxMorceaux) return somme / n;
        final entree = [
          List.generate(
              128,
              (r) => List.generate(
                  128, (c) => [y[(top + r) * v.w + left + c].toDouble()]))
        ];
        it.run(entree, sortie);
        somme += sortie[0][0];
        n++;
      }
    }
  }
  return n == 0 ? 0 : somme / n;
}

class Accueil extends StatefulWidget {
  const Accueil({super.key});
  @override
  State<Accueil> createState() => _AccueilState();
}

class _AccueilState extends State<Accueil> {
  String etat = 'Choisis une vidéo au format .y4m';
  bool occupe = false;
  double? sDct, sDwt;
  String? nom;

  Future<void> analyser() async {
    final choix = await FilePicker.platform.pickFiles(type: FileType.any);
    if (choix == null || choix.files.single.path == null) return;
    final chemin = choix.files.single.path!;
    setState(() {
      occupe = true;
      sDct = null;
      sDwt = null;
      nom = choix.files.single.name;
      etat = 'Lecture de la vidéo…';
    });
    try {
      final octets = await File(chemin).readAsBytes();
      final v = lireY4m(octets);
      setState(() => etat = 'Analyse de ${v.images.length} images…');
      await Future.delayed(const Duration(milliseconds: 100));
      final m1 = await Interpreter.fromAsset('assets/dct.tflite');
      final m2 = await Interpreter.fromAsset('assets/dwt.tflite');
      final a = noter(m1, v);
      final b = noter(m2, v);
      m1.close();
      m2.close();
      setState(() {
        sDct = a;
        sDwt = b;
        etat = 'Analyse terminée';
      });
    } catch (e) {
      setState(() => etat = 'Erreur : $e');
    } finally {
      setState(() => occupe = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final suspect = (sDct ?? 0) > 0.5 || (sDwt ?? 0) > 0.5;
    return Scaffold(
      appBar: AppBar(title: const Text('Détecteur de message caché')),
      body: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            FilledButton.icon(
              onPressed: occupe ? null : analyser,
              icon: const Icon(Icons.video_file),
              label: const Text('Choisir une vidéo (.y4m)'),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: occupe
                  ? null
                  : () => Navigator.push(context,
                      MaterialPageRoute(builder: (_) => const PageDeepfake())),
              icon: const Icon(Icons.face_retouching_natural),
              label: const Text('Détecter un DeepFake (photo ou vidéo)'),
            ),
            const SizedBox(height: 16),
            if (nom != null) Text('Fichier : $nom'),
            Text(etat),
            if (occupe) const Padding(
                padding: EdgeInsets.only(top: 12),
                child: LinearProgressIndicator()),
            if (sDct != null && sDwt != null) ...[
              const SizedBox(height: 20),
              Card(
                color: suspect ? Colors.red.shade50 : Colors.green.shade50,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        suspect
                            ? 'Message caché probable'
                            : 'Aucun message détecté',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      const SizedBox(height: 8),
                      Text('Modèle fréquentiel (DCT) : ${(sDct! * 100).toStringAsFixed(1)} %'),
                      Text('Modèle ondelettes (DWT) : ${(sDwt! * 100).toStringAsFixed(1)} %'),
                    ],
                  ),
                ),
              ),
            ],
            const Spacer(),
            const Text(
              'Fonctionne avec des vidéos non compressées (.y4m). '
              'Les vidéos mp4 compressées ne sont pas fiables pour ce détecteur.',
              style: TextStyle(fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }
}