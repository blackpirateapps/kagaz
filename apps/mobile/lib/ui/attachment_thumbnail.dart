import 'dart:async';
import 'dart:ui' as ui;

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/rendering.dart';

import '../vault/driver.dart';
import '../vault/models.dart';

class AttachmentThumbnail extends StatefulWidget {
  const AttachmentThumbnail({
    super.key,
    required this.driver,
    required this.file,
    required this.fallback,
    this.documentId,
    this.active = true,
  });

  final VaultDriver driver;
  final Attachment file;
  final Widget fallback;
  final String? documentId;
  final bool active;

  @override
  State<AttachmentThumbnail> createState() => _AttachmentThumbnailState();
}

class _AttachmentThumbnailState extends State<AttachmentThumbnail> {
  ScrollPosition? _position;
  ui.Image? _image;
  bool _scheduled = false;
  bool _visible = false;
  bool _currentRoute = false;
  int _generation = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final position = Scrollable.maybeOf(context)?.position;
    if (_position != position) {
      _position?.removeListener(_scheduleCheck);
      _position = position;
      _position?.addListener(_scheduleCheck);
    }
    _currentRoute =
        (ModalRoute.isCurrentOf(context) ?? true) && TickerMode.valuesOf(context).enabled;
    _scheduleCheck();
  }

  @override
  void didUpdateWidget(covariant AttachmentThumbnail oldWidget) {
    super.didUpdateWidget(oldWidget);
    _scheduleCheck();
  }

  @override
  void dispose() {
    _position?.removeListener(_scheduleCheck);
    _image?.dispose();
    super.dispose();
  }

  void _scheduleCheck() {
    if (_scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (mounted) _checkVisibility();
    });
  }

  bool _intersectsViewport() {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return false;
    final viewport = RenderAbstractViewport.maybeOf(box);
    if (viewport is! RenderBox) return false;
    final viewportBox = viewport as RenderBox;
    if (!viewportBox.hasSize) return false;
    final bounds = MatrixUtils.transformRect(
      box.getTransformTo(viewportBox),
      box.paintBounds,
    );
    return bounds.overlaps(viewportBox.paintBounds);
  }

  void _checkVisibility() {
    final kind = widget.file.kind;
    final visible =
        widget.active &&
        _currentRoute &&
        (kind.isImage || kind == FileKind.pdf) &&
        _intersectsViewport();
    if (_visible == visible) return;
    _visible = visible;
    final generation = ++_generation;
    if (visible) {
      unawaited(_load(generation));
    } else if (_image != null) {
      _image!.dispose();
      setState(() => _image = null);
    }
  }

  Future<void> _load(int generation) async {
    bool current() =>
        mounted &&
        _visible &&
        _generation == generation &&
        widget.driver.stage == VaultStage.open;
    try {
      final png = await widget.driver.thumbnail(
        widget.file,
        documentId: widget.documentId,
        visible: current,
      );
      if (png == null) return;
      final ui.ImmutableBuffer buffer;
      try {
        if (!current()) return;
        buffer = await ui.ImmutableBuffer.fromUint8List(png);
      } finally {
        png.fillRange(0, png.length, 0);
      }
      if (!current()) {
        buffer.dispose();
        return;
      }
      // The codec takes ownership of the buffer.
      final codec = await ui.instantiateImageCodecFromBuffer(buffer);
      try {
        final image = (await codec.getNextFrame()).image;
        if (current()) {
          setState(() => _image = image);
        } else {
          image.dispose();
        }
      } finally {
        codec.dispose();
      }
    } on Exception {
      // A damaged file or an offline cache miss keeps the file icon visible.
    }
  }

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: 45,
    child: _image != null
        ? ClipRRect(
            borderRadius: BorderRadius.circular(9),
            child: ColoredBox(
              color: CupertinoColors.systemGrey6.resolveFrom(context),
              child: RawImage(image: _image, fit: BoxFit.contain),
            ),
          )
        : widget.fallback,
  );
}
