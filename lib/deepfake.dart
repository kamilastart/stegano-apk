import 'dart:io';
import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;
import 'package:tflite_flutter/tflite_flutter.dart';
import 'package:ym_video_thumbnail/ym_video_thumbnail.dart';

class PageDeepfake extends StatefulWidget {
  const PageDeepfake({super.key});
  @override
  State<PageDeepfake> createState() => _PageDeepfakeState();
}

class _PageDeepfakeState extends State<PageDeepfake> {
  String etat = 'Choisis une photo de visage ou une vidéo';
  bool occupe = false;
  double? score; // probabilité que le visage soit authentique
  int nbImages = 0;
  String? nom;

  /// Recadre le centre de l'image en carré, puis 224x224, valeurs de 0 à 255.
  List<List<List<List<double>>>> preparer(Uint8List octets) {
    final src = img.decodeImage(octets);
    if (src == null) throw 'Image illisible';
    final cote = src.width < src.height ? src.width : src.height;
    final rogne = img.copyCrop(src,
        x: (src.width - cote) ~/ 2,
        y: (src.height - cote) ~/ 2,
        width: cote,
        height: cote);
    final p = img.copyResize(rogne,
        width: 224, height: 224, interpolation: img.Interpolation.average);
    return [
      List.generate(
          224,
          (y) => List.generate(224, (x) {
                final px = p.getPixel(x, y);
                return [px.r.toDouble(), px.g.toDouble(), px.b.toDouble()];
              }))
    ];
  }

  Future<void> analyser() async {
    final choix = await FilePicker.platform.pickFiles(type: FileType.any);
    final f = choix?.files.single;
    if (f == null || f.path == null) return;
    final chemin = f.path!;
    setState(() {
      occupe = true;
      score = null;
      nom = f.name;
      etat = 'Préparation…';
    });
    try {
      final ext = chemin.toLowerCase().split('.').last;
      final estImage = ['jpg', 'jpeg', 'png', 'webp', 'bmp'].contains(ext);
      final images = <Uint8List>[];
      if (estImage) {
        images.add(await File(chemin).readAsBytes());
      } else {
        for (final t in [500, 1500, 2500, 3500, 4500]) {
          final b = await VideoThumbnail.thumbnailData(
              video: chemin,
              imageFormat: ImageFormat.JPEG,
              timeMs: t,
              quality: 95);
          if (b != null) images.add(b);
        }
      }
      if (images.isEmpty) throw 'Aucune image extraite';
      setState(() => etat = 'Analyse de ${images.length} image(s)…');
      await Future.delayed(const Duration(milliseconds: 100));
      final it = await Interpreter.fromAsset('assets/deepfake.tflite');
      double somme = 0;
      for (final b in images) {
        final sortie = List.generate(1, (_) => List.filled(1, 0.0));
        it.run(preparer(b), sortie);
        somme += sortie[0][0];
      }
      it.close();
      setState(() {
        score = somme / images.length;
        nbImages = images.length;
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
    final faux = (score ?? 1) < 0.5;
    return Scaffold(
      appBar: AppBar(title: const Text('Détecteur de DeepFake')),
      body: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            FilledButton.icon(
              onPressed: occupe ? null : analyser,
              icon: const Icon(Icons.video_file),
              label: const Text('Choisir une photo ou une vidéo'),
            ),
            const SizedBox(height: 16),
            if (nom != null) Text('Fichier : $nom'),
            Text(etat),
            if (occupe)
              const Padding(
                  padding: EdgeInsets.only(top: 12),
                  child: LinearProgressIndicator()),
            if (score != null) ...[
              const SizedBox(height: 20),
              Card(
                color: faux ? Colors.red.shade50 : Colors.green.shade50,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        faux
                            ? 'DeepFake probable'
                            : 'Visage probablement authentique',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      const SizedBox(height: 8),
                      Text(
                          "Probabilité d'authenticité : ${(score! * 100).toStringAsFixed(1)} %"),
                      Text('Images analysées : $nbImages'),
                    ],
                  ),
                ),
              ),
            ],
            const Spacer(),
            const Text(
              'Le modèle analyse le carré central de chaque image : le visage doit être au centre. '
              'Résultat indicatif, non fiable sur toutes les méthodes de génération.',
              style: TextStyle(fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }
}