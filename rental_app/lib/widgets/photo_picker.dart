import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:image_picker/image_picker.dart';

import '../api/rental_api.dart';

/// Picks photos (gallery, or camera on phones) and shows them as thumbnails.
class PhotoPicker extends StatelessWidget {
  const PhotoPicker({super.key, required this.photos, required this.onChanged, this.max = 8, this.label = 'Add photos'});

  final List<UploadFile> photos;
  final ValueChanged<List<UploadFile>> onChanged;
  final int max;
  final String label;

  Future<void> _pick(BuildContext context, ImageSource source) async {
    final picker = ImagePicker();
    final files = source == ImageSource.camera
        ? [?await picker.pickImage(source: source, maxWidth: 1600, imageQuality: 85)]
        : await picker.pickMultiImage(maxWidth: 1600, imageQuality: 85);
    final added = <UploadFile>[];
    for (final f in files) {
      added.add(UploadFile(await f.readAsBytes(), f.name));
    }
    onChanged([...photos, ...added].take(max).toList());
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Wrap(spacing: 8, runSpacing: 8, children: [
      for (var i = 0; i < photos.length; i++)
        Stack(children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: Image.memory(Uint8List.fromList(photos[i].bytes), width: 76, height: 76, fit: BoxFit.cover),
          ),
          Positioned(
            top: 0,
            right: 0,
            child: InkWell(
              onTap: () => onChanged([...photos]..removeAt(i)),
              child: const CircleAvatar(radius: 11, backgroundColor: Colors.black54,
                  child: Icon(Icons.close, size: 14, color: Colors.white)),
            ),
          ),
        ]),
      if (photos.length < max) ...[
        _AddTile(icon: Icons.add_photo_alternate_outlined, label: label, color: scheme.primary,
            onTap: () => _pick(context, ImageSource.gallery)),
        if (!kIsWeb)
          _AddTile(icon: Icons.photo_camera_outlined, label: 'Camera', color: scheme.primary,
              onTap: () => _pick(context, ImageSource.camera)),
      ],
    ]);
  }
}

class _AddTile extends StatelessWidget {
  const _AddTile({required this.icon, required this.label, required this.color, required this.onTap});

  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          width: 76,
          height: 76,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: color.withValues(alpha: .5)),
          ),
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(icon, color: color),
            const SizedBox(height: 2),
            Text(label, textAlign: TextAlign.center, style: TextStyle(fontSize: 11, color: color)),
          ]),
        ),
      );
}

/// Photo URLs in a horizontal strip; tap to enlarge.
class PhotoStrip extends StatelessWidget {
  const PhotoStrip(this.urls, {super.key, this.size = 72});

  final List<String> urls;
  final double size;

  @override
  Widget build(BuildContext context) {
    if (urls.isEmpty) return const SizedBox.shrink();
    return SizedBox(
      height: size,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: urls.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (c, i) => InkWell(
          onTap: () => showDialog(
            context: c,
            builder: (_) => Dialog(child: InteractiveViewer(child: Image.network(urls[i]))),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: Image.network(urls[i], width: size, height: size, fit: BoxFit.cover,
                errorBuilder: (_, _, _) => SizedBox(width: size, height: size, child: const Icon(Icons.broken_image))),
          ),
        ),
      ),
    );
  }
}
