import 'dart:ffi' hide Size;
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as p;
import 'package:pdfium_dart/pdfium_dart.dart';
import 'package:pdfrx/pdfrx.dart';

typedef ToJpeg = Future<Uint8List> Function(Uint8List bgra, int width, int height, int quality);

/// How sharp the pictures stay: dots in an inch, and the quality of the JPEG.
const _steps = [(170, 74), (140, 66), (115, 58), (95, 50), (78, 42), (62, 34), (50, 28)];

/// Makes a PDF smaller by making its pictures smaller. Letters stay letters.
///
/// Goes down step by step until the file is under [limit] bytes. Gives back the
/// smallest it can reach, also when that is still over the limit.
Future<File> makeSmaller(String path, String folder, {required int? limit, required ToJpeg toJpeg, void Function(double part)? onProgress}) async {
  final before = await File(path).length();
  File? best;
  for (final (i, (dots, quality)) in (limit == null ? _steps.skip(1).take(1) : _steps).indexed) {
    final file = await _once(path, folder, dots, quality, toJpeg, (part) => onProgress?.call((i + part) / (limit == null ? 1 : _steps.length)));
    if (best != null && await file.length() >= await best.length()) {
      await file.delete();
    } else {
      await best?.delete();
      best = file;
    }
    if (limit != null && await best.length() <= limit) break;
  }
  if (await best!.length() >= before) {
    await best.delete();
    best = await File(path).copy(p.join(folder, 'same-${DateTime.now().microsecondsSinceEpoch}.pdf'));
  }
  return best;
}

Future<File> _once(String path, String folder, int dots, int quality, ToJpeg toJpeg, void Function(double) onProgress) async {
  final document = await PdfDocument.openFile(path);
  final result = await PdfDocument.createNew(sourceName: 'smaller');
  try {
    for (final page in document.pages) {
      onProgress(page.pageNumber / document.pages.length * 0.9);
      final places = await document.useNativeDocumentHandle((handle) => _pictures(handle, page));
      final fresh = <int, Uint8List>{};
      for (final MapEntry(key: index, value: box) in places.entries) {
        final scale = dots / 72;
        final width = max(1, (box.width * scale).round()), height = max(1, (box.height * scale).round());
        final image = await page.render(
          x: (box.left * scale).round(),
          y: (box.top * scale).round(),
          width: width,
          height: height,
          fullWidth: page.width * scale,
          fullHeight: page.height * scale,
          backgroundColor: 0xFFFFFFFF,
        );
        if (image == null) continue;
        fresh[index] = await toJpeg(image.pixels, image.width, image.height, quality);
        image.dispose();
      }
      if (fresh.isEmpty) continue;
      await document.useNativeDocumentHandle((handle) => _replace(handle, page, fresh, places));
    }
    // Only pages that are carried over take their pictures along, so the old ones stay behind.
    result.pages = document.pages;
    final file = File(p.join(folder, 'smaller-${DateTime.now().microsecondsSinceEpoch}.pdf'));
    await file.writeAsBytes(await result.encodePdf(), flush: true);
    onProgress(1);
    return file;
  } finally {
    await result.dispose();
    await document.dispose();
  }
}

/// The pictures of a page that are worth the work: their number on the page and their place, y from the top.
Map<int, Rect> _pictures(int handle, PdfPage of) {
  final pdfium = getPdfium(modulePath: Pdfrx.pdfiumModulePath);
  final page = pdfium.FPDF_LoadPage(FPDF_DOCUMENT.fromAddress(handle), of.pageNumber - 1);
  if (page == nullptr) return const {};
  final result = <int, Rect>{};
  using((arena) {
    final left = arena<Float>(), bottom = arena<Float>(), right = arena<Float>(), top = arena<Float>();
    final count = pdfium.FPDFPage_CountObjects(page);
    for (var i = 0; i < count; i++) {
      final object = pdfium.FPDFPage_GetObject(page, i);
      if (pdfium.FPDFPageObj_GetType(object) != 3) continue;
      if (pdfium.FPDFImageObj_GetImageDataRaw(object, nullptr, 0) < 12000) continue;
      pdfium.FPDFPageObj_GetBounds(object, left, bottom, right, top);
      final box = PdfRect(left.value, top.value, right.value, bottom.value).toRect(page: of);
      if (box.width > 20 && box.height > 20) result[i] = box;
    }
  });
  pdfium.FPDF_ClosePage(page);
  return result;
}

void _replace(int handle, PdfPage of, Map<int, Uint8List> fresh, Map<int, Rect> places) {
  final pdfium = getPdfium(modulePath: Pdfrx.pdfiumModulePath);
  final page = pdfium.FPDF_LoadPage(FPDF_DOCUMENT.fromAddress(handle), of.pageNumber - 1);
  if (page == nullptr) return;
  using((arena) {
    final pages = arena<FPDF_PAGE>()..value = page;
    for (final MapEntry(key: index, value: jpeg) in fresh.entries) {
      final object = pdfium.FPDFPage_GetObject(page, index);
      if (pdfium.FPDFImageObj_GetImageDataRaw(object, nullptr, 0) <= jpeg.length) continue;
      final reader = NativeCallable<Int Function(Pointer<Void>, UnsignedLong, Pointer<UnsignedChar>, UnsignedLong)>.isolateLocal(
        (Pointer<Void> _, int at, Pointer<UnsignedChar> out, int size) {
          if (at + size > jpeg.length) return 0;
          out.cast<Uint8>().asTypedList(size).setAll(0, Uint8List.sublistView(jpeg, at, at + size));
          return 1;
        },
        exceptionalReturn: 0,
      );
      final access = arena<FPDF_FILEACCESS>();
      access.ref
        ..m_FileLen = jpeg.length
        ..m_GetBlock = reader.nativeFunction.cast()
        ..m_Param = nullptr;
      if (pdfium.FPDFImageObj_LoadJpegFileInline(pages, 1, object, access) != 0) {
        // The new picture is cut straight from the page as it is seen, so it also lies straight on it.
        final box = places[index]!;
        final a = box.bottomLeft.toPdfPoint(page: of), b = box.bottomRight.toPdfPoint(page: of), c = box.topLeft.toPdfPoint(page: of);
        final matrix = arena<FS_MATRIX>();
        matrix.ref
          ..a = b.x - a.x
          ..b = b.y - a.y
          ..c = c.x - a.x
          ..d = c.y - a.y
          ..e = a.x
          ..f = a.y;
        pdfium.FPDFPageObj_SetMatrix(object, matrix);
      }
      reader.close();
    }
  });
  pdfium.FPDFPage_GenerateContent(page);
  pdfium.FPDF_ClosePage(page);
}
