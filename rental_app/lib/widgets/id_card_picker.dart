import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:image_picker/image_picker.dart';

import '../api/rental_api.dart';

// ───────────────────────── GOVERNMENT ID ─────────────────────────

/// Mandatory photos of both sides of a government-issued ID card.
class IdCardSection extends StatelessWidget {
  const IdCardSection({super.key, 
    required this.front,
    required this.back,
    required this.onFront,
    required this.onBack,
    this.serverError = _none,
  });

  static String? _none(String field) => null;

  final UploadFile? front;
  final UploadFile? back;
  final ValueChanged<UploadFile> onFront;
  final ValueChanged<UploadFile> onBack;
  final String? Function(String field) serverError;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: scheme.primary.withValues(alpha: .06),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: scheme.primary.withValues(alpha: .2)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.verified_user_rounded, color: scheme.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Verify your identity',
                  style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800),
                ),
              ),
              Text(
                'Required',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: scheme.error,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'Upload clear photos of the front and back of your government-issued '
            'ID card (e.g. CNIC). It keeps the marketplace safe for everyone. '
            'Only administrators can see these photos.',
            style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
          ),
          const SizedBox(height: 14),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _IdCardField(
                  label: 'Front side',
                  value: front,
                  onChanged: onFront,
                  validator: (v) => v == null
                      ? 'Add the front photo'
                      : serverError('id_card_front'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _IdCardField(
                  label: 'Back side',
                  value: back,
                  onChanged: onBack,
                  validator: (v) => v == null
                      ? 'Add the back photo'
                      : serverError('id_card_back'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Icon(Icons.lock_outline_rounded, size: 14, color: scheme.onSurfaceVariant),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'Make sure all text is readable and the whole card is in the photo.',
                  style: theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _IdCardField extends StatelessWidget {
  const _IdCardField({
    required this.label,
    required this.value,
    required this.onChanged,
    required this.validator,
  });

  final String label;
  final UploadFile? value;
  final ValueChanged<UploadFile> onChanged;
  final FormFieldValidator<UploadFile> validator;

  Future<UploadFile?> _pick(BuildContext context) async {
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text(
                'ID card · $label',
                style: Theme.of(c).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('Take a photo'),
              onTap: () => Navigator.pop(c, ImageSource.camera),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('Choose from gallery'),
              onTap: () => Navigator.pop(c, ImageSource.gallery),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (source == null) return null;
    final x = await ImagePicker().pickImage(
      source: source,
      maxWidth: 1600,
      imageQuality: 85,
    );
    if (x == null) return null;
    return UploadFile(await x.readAsBytes(), x.name);
  }

  @override
  Widget build(BuildContext context) {
    return FormField<UploadFile>(
      // Rebuild the field when the parent's value changes.
      key: ValueKey(value),
      initialValue: value,
      validator: validator,
      builder: (field) {
        final scheme = Theme.of(context).colorScheme;
        final file = field.value;
        final hasError = field.hasError;
        final borderColor = hasError
            ? scheme.error
            : file != null
                ? scheme.primary
                : scheme.outlineVariant;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(
              button: true,
              label: file == null ? 'Add ID card $label photo' : 'Change ID card $label photo',
              child: Material(
                color: Theme.of(context).cardTheme.color ?? scheme.surface,
                borderRadius: BorderRadius.circular(12),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () async {
                    final f = await _pick(context);
                    if (f == null) return;
                    field.didChange(f);
                    onChanged(f);
                  },
                  child: Container(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: borderColor, width: file != null || hasError ? 1.6 : 1),
                    ),
                    child: AspectRatio(
                      aspectRatio: 1.586, // ID-1 card shape
                      child: file == null
                          ? Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(
                                  Icons.badge_outlined,
                                  size: 30,
                                  color: hasError ? scheme.error : scheme.primary,
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  label,
                                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                                ),
                                Text(
                                  'Tap to add',
                                  style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
                                ),
                              ],
                            )
                          : Stack(
                              fit: StackFit.expand,
                              children: [
                                Image.memory(
                                  file.bytes is Uint8List
                                      ? file.bytes as Uint8List
                                      : Uint8List.fromList(file.bytes),
                                  fit: BoxFit.cover,
                                ),
                                Positioned(
                                  top: 6,
                                  right: 6,
                                  child: CircleAvatar(
                                    radius: 11,
                                    backgroundColor: scheme.primary,
                                    child: Icon(Icons.check, size: 14, color: scheme.onPrimary),
                                  ),
                                ),
                                Positioned(
                                  left: 0,
                                  right: 0,
                                  bottom: 0,
                                  child: Container(
                                    color: Colors.black54,
                                    padding: const EdgeInsets.symmetric(vertical: 4),
                                    child: Text(
                                      '$label · Change',
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                    ),
                  ),
                ),
              ),
            ),
            if (hasError)
              Padding(
                padding: const EdgeInsets.only(top: 6, left: 4),
                child: Text(
                  field.errorText!,
                  style: TextStyle(color: scheme.error, fontSize: 12),
                ),
              ),
          ],
        );
      },
    );
  }
}
