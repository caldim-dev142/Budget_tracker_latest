import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/utils/app_feedback.dart';
import 'receipt_store.dart';

/// Picks a receipt photo, already compressed by the picker (max 1600px,
/// JPEG quality 70 — typically 150–400 KB). Returns null when cancelled.
Future<Uint8List?> pickReceiptImage(ImageSource source) async {
  final x = await ImagePicker().pickImage(
    source: source,
    maxWidth: 1600,
    maxHeight: 1600,
    imageQuality: 70,
  );
  if (x == null) return null;
  return x.readAsBytes();
}

/// Receipt row for the Add / Edit transaction screen.
///
/// For an existing transaction ([entryId] saved already) changes are written
/// immediately. For a new one, the picked photo is held in [pendingBytes] and
/// saved by the screen after the transaction itself is saved.
class ReceiptSection extends ConsumerStatefulWidget {
  const ReceiptSection({
    super.key,
    required this.entryId,
    required this.isSaved,
    required this.onPendingChanged,
    this.pendingBytes,
  });

  final String entryId;
  final bool isSaved;
  final Uint8List? pendingBytes;
  final ValueChanged<Uint8List?> onPendingChanged;

  @override
  ConsumerState<ReceiptSection> createState() => _ReceiptSectionState();
}

class _ReceiptSectionState extends ConsumerState<ReceiptSection> {
  bool _busy = false;

  Future<void> _choose() async {
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      builder: (sCtx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('Take photo'),
              onTap: () => Navigator.pop(sCtx, ImageSource.camera),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('Choose from gallery'),
              onTap: () => Navigator.pop(sCtx, ImageSource.gallery),
            ),
          ],
        ),
      ),
    );
    if (source == null || !mounted) return;
    setState(() => _busy = true);
    try {
      final bytes = await pickReceiptImage(source);
      if (bytes == null || !mounted) return;
      if (widget.isSaved) {
        await ref.read(receiptStoreProvider).save(widget.entryId, bytes);
        final file = await ref.read(receiptStoreProvider).find(widget.entryId);
        if (file != null) await FileImage(file).evict();
        ref.invalidate(receiptFileProvider(widget.entryId));
        if (mounted) AppFeedback.showSuccess(context, 'Receipt saved');
      } else {
        widget.onPendingChanged(bytes);
      }
    } catch (e) {
      if (mounted) AppFeedback.showError(context, 'Could not attach the receipt', error: e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _remove() async {
    final ok = await AppFeedback.showConfirmDialog(
      context,
      title: 'Remove receipt?',
      message: 'The photo is deleted from this phone. The transaction is kept.',
      confirmLabel: 'Remove',
      isDestructive: true,
    );
    if (!ok || !mounted) return;
    if (widget.isSaved) {
      try {
        await ref.read(receiptStoreProvider).remove(widget.entryId);
        ref.invalidate(receiptFileProvider(widget.entryId));
      } catch (e) {
        if (mounted) AppFeedback.showError(context, 'Could not remove the receipt', error: e);
      }
    } else {
      widget.onPendingChanged(null);
    }
  }

  void _view(ImageProvider image) {
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
          backgroundColor: Colors.black,
          foregroundColor: Colors.white,
          title: const Text('Receipt'),
        ),
        body: Center(
          child: InteractiveViewer(maxScale: 5, child: Image(image: image)),
        ),
      ),
    ));
  }

  ImageProvider? _resolveImage(File? savedFile, Uint8List? pending) {
    if (widget.isSaved) {
      return savedFile == null ? null : FileImage(savedFile);
    }
    return pending == null ? null : MemoryImage(pending);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final File? savedFile =
        widget.isSaved ? ref.watch(receiptFileProvider(widget.entryId)).valueOrNull : null;
    final Uint8List? pending = widget.pendingBytes;
    final ImageProvider? image = _resolveImage(savedFile, pending);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.5)),
        ),
        child: Row(
          children: [
            if (image != null)
              GestureDetector(
                onTap: () => _view(image),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: Image(
                    image: image,
                    width: 56,
                    height: 56,
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => const SizedBox(
                      width: 56,
                      height: 56,
                      child: Icon(Icons.broken_image_outlined),
                    ),
                  ),
                ),
              )
            else
              Icon(Icons.receipt_long_outlined, color: cs.primary),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                image == null ? 'Receipt photo (optional)' : 'Receipt attached',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
            if (_busy)
              const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
            else if (image == null)
              TextButton.icon(
                onPressed: _choose,
                icon: const Icon(Icons.add_a_photo_outlined),
                label: const Text('Attach'),
              )
            else ...[
              IconButton(tooltip: 'Replace', icon: const Icon(Icons.autorenew_rounded), onPressed: _choose),
              IconButton(tooltip: 'Remove', icon: Icon(Icons.delete_outline_rounded, color: cs.error), onPressed: _remove),
            ],
          ],
        ),
      ),
    );
  }
}
