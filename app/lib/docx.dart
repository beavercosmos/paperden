import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

/// Letters with one look.
class WordRun {
  WordRun(this.text, {this.size, this.font, this.color, this.bold = false, this.italic = false, this.rtl = false, this.field});

  String text;
  final double? size;
  final String? font;

  /// Six hex digits, or null for black.
  final String? color;
  final bool bold;
  final bool italic;
  final bool rtl;

  /// PAGE or NUMPAGES: Word fills in the number itself.
  final String? field;

  bool looksLike(WordRun other) =>
      other.size == size && other.font == font && other.color == color && other.bold == bold &&
      other.italic == italic && other.rtl == rtl && other.field == null && field == null;
}

enum WordAlign { start, center, end, justify }

sealed class WordPart {}

class WordParagraph extends WordPart {
  WordParagraph(this.runs, {
    this.align = WordAlign.start,
    this.rtl = false,
    this.heading = 0,
    this.before = 0,
    this.after = 0,
    this.line = 1,
    this.indent = 0,
    this.firstLine = 0,
    this.tabs = const [],
    this.newPage = false,
  });

  final List<WordRun> runs;
  final WordAlign align;
  final bool rtl;

  /// 1 to 3, or 0 for normal text.
  final int heading;
  final double before;
  final double after;

  /// Line spacing in natural lines of the font.
  final double line;
  final double indent;

  /// Negative when the first line hangs out, as in a list.
  final double firstLine;
  final List<double> tabs;
  bool newPage;
}

class WordPicture extends WordPart {
  WordPicture(this.bytes, this.width, this.height, {this.jpeg = true, this.align = WordAlign.start, this.before = 0, this.newPage = false});

  final Uint8List bytes;
  final double width;
  final double height;
  final bool jpeg;
  final WordAlign align;
  final double before;
  bool newPage;
}

class WordCell {
  WordCell(this.content, {this.across = 1, this.joinsAbove = false, this.joinsBelow = false, this.fill});

  final List<WordParagraph> content;
  final int across;
  final bool joinsAbove;
  final bool joinsBelow;
  final String? fill;
}

class WordTable extends WordPart {
  WordTable(this.widths, this.rows, {this.heights = const [], this.indent = 0});

  final List<double> widths;
  final List<double> heights;
  final List<List<WordCell>> rows;
  final double indent;
}

class WordSheet {
  const WordSheet({required this.width, required this.height, this.left = 72, this.right = 72, this.top = 72, this.bottom = 72, this.headerAt = 36, this.footerAt = 36});

  final double width;
  final double height;
  final double left;
  final double right;
  final double top;
  final double bottom;
  final double headerAt;
  final double footerAt;

  bool sameAs(WordSheet o) => (o.width - width).abs() < 2 && (o.height - height).abs() < 2;
}

/// Pages of one size, with their header and footer.
class WordSection {
  WordSection(this.sheet, this.parts, {this.header, this.footer});

  final WordSheet sheet;
  final List<WordPart> parts;
  final WordParagraph? header;
  final WordParagraph? footer;
}

/// Writes a .docx file that Word, Google Docs and Paperden can open.
class DocxWriter {
  DocxWriter({this.font = 'Calibri', this.size = 11});

  final String font;
  final double size;
  final _pictures = <WordPicture>[];
  final _edges = <(String, WordParagraph)>[];

  static const _space = 'xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" '
      'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" '
      'xmlns:wp="http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing" '
      'xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" '
      'xmlns:pic="http://schemas.openxmlformats.org/drawingml/2006/picture"';
  static const _head = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n';
  static const _rel = 'http://schemas.openxmlformats.org/officeDocument/2006/relationships';

  Uint8List write(List<WordSection> sections) {
    final body = StringBuffer();
    for (final (i, section) in sections.indexed) {
      final last = i == sections.length - 1;
      section.parts.forEach(_part(body));
      final end = _sectionEnd(section);
      if (last) {
        if (section.parts.isEmpty || section.parts.last is WordTable) body.write('<w:p/>');
        body.write(end);
      } else {
        body.write('<w:p><w:pPr><w:spacing w:before="0" w:after="0" w:line="20" w:lineRule="exact"/>$end</w:pPr></w:p>');
      }
    }

    final archive = Archive();
    void add(String name, List<int> bytes) => archive.addFile(ArchiveFile(name, bytes.length, bytes));
    void text(String name, String xml) => add(name, utf8.encode(_head + xml));

    final kinds = StringBuffer();
    final links = StringBuffer('<Relationship Id="styles" Type="$_rel/styles" Target="styles.xml"/>');
    for (final (i, (kind, paragraph)) in _edges.indexed) {
      final tag = kind == 'header' ? 'hdr' : 'ftr';
      final xml = StringBuffer();
      _paragraph(xml, paragraph);
      text('word/$kind$i.xml', '<w:$tag $_space>$xml</w:$tag>');
      kinds.write('<Override PartName="/word/$kind$i.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.$kind+xml"/>');
      links.write('<Relationship Id="edge$i" Type="$_rel/$kind" Target="$kind$i.xml"/>');
    }
    for (final (i, picture) in _pictures.indexed) {
      final ending = picture.jpeg ? 'jpg' : 'png';
      add('word/media/picture$i.$ending', picture.bytes);
      links.write('<Relationship Id="picture$i" Type="$_rel/image" Target="media/picture$i.$ending"/>');
    }
    text('[Content_Types].xml', '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
        '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
        '<Default Extension="xml" ContentType="application/xml"/><Default Extension="jpg" ContentType="image/jpeg"/><Default Extension="png" ContentType="image/png"/>'
        '<Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>'
        '<Override PartName="/word/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/>$kinds</Types>');
    text('_rels/.rels', '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
        '<Relationship Id="main" Type="$_rel/officeDocument" Target="word/document.xml"/></Relationships>');
    text('word/_rels/document.xml.rels', '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">$links</Relationships>');
    text('word/styles.xml', _styles());
    text('word/document.xml', '<w:document $_space><w:body>$body</w:body></w:document>');
    return ZipEncoder().encodeBytes(archive);
  }

  String _styles() {
    final heading = [
      for (final (level, letters) in [(1, 16.0), (2, 13.0), (3, 12.0)])
        '<w:style w:type="paragraph" w:styleId="Heading$level"><w:name w:val="heading $level"/><w:basedOn w:val="Normal"/><w:next w:val="Normal"/><w:qFormat/>'
            '<w:pPr><w:keepNext/><w:outlineLvl w:val="${level - 1}"/></w:pPr><w:rPr><w:b/><w:bCs/><w:sz w:val="${_half(letters)}"/><w:szCs w:val="${_half(letters)}"/></w:rPr></w:style>',
    ].join();
    return '<w:styles $_space><w:docDefaults><w:rPrDefault><w:rPr><w:rFonts w:ascii="${_x(font)}" w:hAnsi="${_x(font)}" w:cs="Arial"/>'
        '<w:sz w:val="${_half(size)}"/><w:szCs w:val="${_half(size)}"/></w:rPr></w:rPrDefault><w:pPrDefault><w:pPr><w:spacing w:before="0" w:after="0" w:line="240" w:lineRule="auto"/></w:pPr></w:pPrDefault></w:docDefaults>'
        '<w:style w:type="paragraph" w:default="1" w:styleId="Normal"><w:name w:val="Normal"/><w:qFormat/></w:style>$heading'
        '<w:style w:type="table" w:default="1" w:styleId="TableNormal"><w:name w:val="Normal Table"/><w:tblPr><w:tblCellMar><w:left w:w="80" w:type="dxa"/><w:right w:w="80" w:type="dxa"/></w:tblCellMar></w:tblPr></w:style></w:styles>';
  }

  static int _half(double points) => (points * 2).round();
  static int _twentieth(double points) => (points * 20).round();
  static String _x(String text) => const HtmlEscape(HtmlEscapeMode.attribute).convert(text);

  /// XML cannot hold control characters.
  static String _clean(String text) => const HtmlEscape(HtmlEscapeMode.element).convert(text.replaceAll(RegExp(r'[\u0000-\u0008\u000B-\u001F\uFFFE\uFFFF]'), ''));

  void Function(WordPart) _part(StringBuffer out) => (part) => switch (part) {
        WordParagraph() => _paragraph(out, part),
        WordPicture() => _picture(out, part),
        WordTable() => _table(out, part),
      };

  static String _alignOf(WordAlign align, bool rtl) => switch (align) {
        WordAlign.start => rtl ? 'start' : 'left',
        WordAlign.center => 'center',
        WordAlign.end => rtl ? 'end' : 'right',
        WordAlign.justify => 'both',
      };

  void _paragraph(StringBuffer out, WordParagraph p) {
    out.write('<w:p><w:pPr>');
    if (p.heading > 0) out.write('<w:pStyle w:val="Heading${p.heading}"/>');
    if (p.newPage) out.write('<w:pageBreakBefore/>');
    if (p.tabs.isNotEmpty) {
      out.write('<w:tabs>');
      for (final tab in p.tabs) {
        out.write('<w:tab w:val="left" w:pos="${_twentieth(tab)}"/>');
      }
      out.write('</w:tabs>');
    }
    if (p.rtl) out.write('<w:bidi/>');
    out.write('<w:spacing w:before="${_twentieth(p.before)}" w:after="${_twentieth(p.after)}" w:line="${(p.line * 240).round()}" w:lineRule="auto"/>');
    if (p.indent > 1 || p.firstLine.abs() > 1) {
      final first = p.firstLine < 0 ? 'w:hanging="${_twentieth(-p.firstLine)}"' : 'w:firstLine="${_twentieth(p.firstLine)}"';
      out.write('<w:ind w:start="${_twentieth(p.indent)}" w:left="${_twentieth(p.indent)}" $first/>');
    }
    if (p.align != WordAlign.start) out.write('<w:jc w:val="${_alignOf(p.align, p.rtl)}"/>');
    out.write('</w:pPr>');
    p.runs.forEach(_run(out, heading: p.heading > 0));
    out.write('</w:p>');
  }

  void Function(WordRun) _run(StringBuffer out, {bool heading = false}) => (run) {
        final look = StringBuffer();
        if (run.font case final font? when font != this.font) look.write('<w:rFonts w:ascii="${_x(font)}" w:hAnsi="${_x(font)}" w:cs="${_x(run.rtl ? font : 'Arial')}"/>');
        if (run.bold) look.write('<w:b/><w:bCs/>');
        if (heading && !run.bold) look.write('<w:b w:val="0"/><w:bCs w:val="0"/>');
        if (run.italic) look.write('<w:i/><w:iCs/>');
        if (run.color case final color?) look.write('<w:color w:val="$color"/>');
        if (run.size case final size?) look.write('<w:sz w:val="${_half(size)}"/><w:szCs w:val="${_half(size)}"/>');
        if (run.rtl) look.write('<w:rtl/><w:lang w:bidi="ur-PK"/>');
        final rPr = look.isEmpty ? '' : '<w:rPr>$look</w:rPr>';
        if (run.field case final field?) {
          out.write('<w:r>$rPr<w:fldChar w:fldCharType="begin"/></w:r><w:r>$rPr<w:instrText xml:space="preserve"> $field </w:instrText></w:r>'
              '<w:r>$rPr<w:fldChar w:fldCharType="separate"/></w:r><w:r>$rPr<w:t>${_clean(run.text)}</w:t></w:r><w:r>$rPr<w:fldChar w:fldCharType="end"/></w:r>');
          return;
        }
        out.write('<w:r>$rPr');
        for (final (i, piece) in run.text.split('\t').indexed) {
          if (i > 0) out.write('<w:tab/>');
          for (final (k, line) in piece.split('\n').indexed) {
            if (k > 0) out.write('<w:br/>');
            if (line.isNotEmpty) out.write('<w:t xml:space="preserve">${_clean(line)}</w:t>');
          }
        }
        out.write('</w:r>');
      };

  void _picture(StringBuffer out, WordPicture p) {
    final id = _pictures.length;
    _pictures.add(p);
    final w = (p.width * 12700).round(), h = (p.height * 12700).round();
    out.write('<w:p><w:pPr>${p.newPage ? '<w:pageBreakBefore/>' : ''}<w:spacing w:before="${_twentieth(p.before)}" w:after="0" w:line="240" w:lineRule="auto"/>'
        '${p.align == WordAlign.start ? '' : '<w:jc w:val="${_alignOf(p.align, false)}"/>'}</w:pPr><w:r><w:drawing><wp:inline distT="0" distB="0" distL="0" distR="0">'
        '<wp:extent cx="$w" cy="$h"/><wp:docPr id="${id + 1}" name="Picture ${id + 1}"/><a:graphic><a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/picture">'
        '<pic:pic><pic:nvPicPr><pic:cNvPr id="${id + 1}" name="Picture ${id + 1}"/><pic:cNvPicPr/></pic:nvPicPr><pic:blipFill><a:blip r:embed="picture$id"/><a:stretch><a:fillRect/></a:stretch></pic:blipFill>'
        '<pic:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="$w" cy="$h"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></pic:spPr></pic:pic></a:graphicData></a:graphic></wp:inline></w:drawing></w:r></w:p>');
  }

  void _table(StringBuffer out, WordTable t) {
    final total = t.widths.fold(0.0, (sum, w) => sum + w);
    const line = 'w:val="single" w:sz="4" w:space="0" w:color="808080"';
    out.write('<w:tbl><w:tblPr><w:tblW w:w="${_twentieth(total)}" w:type="dxa"/><w:tblInd w:w="${_twentieth(t.indent)}" w:type="dxa"/>'
        '<w:tblBorders>${[for (final side in ['top', 'left', 'bottom', 'right', 'insideH', 'insideV']) '<w:$side $line/>'].join()}</w:tblBorders><w:tblLayout w:type="fixed"/></w:tblPr><w:tblGrid>');
    for (final width in t.widths) {
      out.write('<w:gridCol w:w="${_twentieth(width)}"/>');
    }
    out.write('</w:tblGrid>');
    for (final (r, row) in t.rows.indexed) {
      out.write('<w:tr>');
      if (r < t.heights.length) out.write('<w:trPr><w:cantSplit/><w:trHeight w:val="${_twentieth(t.heights[r])}" w:hRule="atLeast"/></w:trPr>');
      var column = 0;
      for (final cell in row) {
        final width = t.widths.skip(column).take(cell.across).fold(0.0, (sum, w) => sum + w);
        column += cell.across;
        out.write('<w:tc><w:tcPr><w:tcW w:w="${_twentieth(width)}" w:type="dxa"/>${cell.across > 1 ? '<w:gridSpan w:val="${cell.across}"/>' : ''}'
            '${cell.joinsAbove ? '<w:vMerge/>' : (cell.joinsBelow ? '<w:vMerge w:val="restart"/>' : '')}'
            '${cell.fill == null ? '' : '<w:shd w:val="clear" w:color="auto" w:fill="${cell.fill}"/>'}</w:tcPr>');
        if (cell.content.isEmpty) out.write('<w:p/>');
        for (final p in cell.content) {
          _paragraph(out, p);
        }
        out.write('</w:tc>');
      }
      out.write('</w:tr>');
    }
    out.write('</w:tbl>');
  }

  String _sectionEnd(WordSection s) {
    final out = StringBuffer('<w:sectPr>');
    for (final (kind, edge) in [('header', s.header), ('footer', s.footer)]) {
      if (edge == null) continue;
      out.write('<w:${kind}Reference w:type="default" r:id="edge${_edges.length}"/>');
      _edges.add((kind, edge));
    }
    final p = s.sheet;
    out.write('<w:type w:val="nextPage"/><w:pgSz w:w="${_twentieth(p.width)}" w:h="${_twentieth(p.height)}"${p.width > p.height ? ' w:orient="landscape"' : ''}/>'
        '<w:pgMar w:top="${_twentieth(p.top)}" w:right="${_twentieth(p.right)}" w:bottom="${_twentieth(p.bottom)}" w:left="${_twentieth(p.left)}" '
        'w:header="${_twentieth(p.headerAt)}" w:footer="${_twentieth(p.footerAt)}" w:gutter="0"/></w:sectPr>');
    return '$out';
  }
}
