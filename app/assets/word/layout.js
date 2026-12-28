// Turns a Word file into sheets of paper that can be printed to a PDF.
// Everything runs on the phone. The page has no way to the internet.
'use strict';

// Free fonts with the same letter widths as the ones Word uses, so lines break in the same places.
const TWINS = {
  Carlito: ['Calibri', 'Calibri Light', 'Carlito', 'Aptos'],
  LiberationSans: ['Arial', 'Helvetica', 'Liberation Sans'],
  LiberationSerif: ['Times New Roman', 'Times', 'Liberation Serif'],
};

function useFonts() {
  const faces = [];
  for (const [file, names] of Object.entries(TWINS)) {
    for (const name of names) {
      for (const [style, weight, slant] of [['Regular', 400, 'normal'], ['Bold', 700, 'normal'], ['Italic', 400, 'italic'], ['BoldItalic', 700, 'italic']]) {
        faces.push(`@font-face{font-family:"${name}";font-weight:${weight};font-style:${slant};src:url("fonts/${file}-${style}.ttf")}`);
      }
    }
  }
  document.getElementById('fonts').textContent = faces.join('\n');
}

const px = (value) => parseFloat(value) || 0;

// The visible height of a sheet, in CSS pixels, as the Word file asks for it.
function sheetOf(section) {
  const style = getComputedStyle(section);
  return { width: section.offsetWidth, height: Math.round(px(style.minHeight)) || Math.round(section.offsetWidth * 1.4142) };
}

function limitOf(section, sheet) {
  const footer = section.querySelector(':scope > footer');
  const below = px(getComputedStyle(section).paddingBottom);
  const top = section.getBoundingClientRect().top;
  return top + sheet.height - Math.max(below, footer ? footer.offsetHeight : 0);
}

// A new sheet with the same header and footer.
function nextSheet(section, article) {
  const copy = section.cloneNode(false);
  for (const child of section.children) {
    if (child === article) copy.append(article.cloneNode(false));
    else if (child.tagName === 'HEADER' || child.tagName === 'FOOTER') copy.append(child.cloneNode(true));
  }
  section.after(copy);
  return copy;
}

// Cuts a table at the last row that still fits. Gives back the rest, or null when not even one row fits.
function cutTable(table, limit) {
  const rows = [...table.rows];
  const first = rows.findIndex((row) => row.getBoundingClientRect().bottom > limit + 0.5);
  if (first <= 0) return null;
  const rest = table.cloneNode(false);
  for (const part of table.children) if (part.tagName === 'COLGROUP') rest.append(part.cloneNode(true));
  const body = document.createElement('tbody');
  for (const row of rows.slice(first)) body.append(row);
  rest.append(body);
  return rest;
}

// Cuts a paragraph after the last line that still fits.
function cutParagraph(p, limit) {
  const walker = document.createTreeWalker(p, NodeFilter.SHOW_TEXT);
  const range = document.createRange();
  let node;
  while ((node = walker.nextNode())) {
    range.selectNodeContents(node);
    if (range.getBoundingClientRect().bottom <= limit + 0.5) continue;
    let low = 0, high = node.length;
    while (low < high) {
      const mid = (low + high) >> 1;
      range.setStart(node, mid);
      range.setEnd(node, mid + 1);
      if (range.getBoundingClientRect().bottom <= limit + 0.5) low = mid + 1; else high = mid;
    }
    const space = node.data.lastIndexOf(' ', low);
    const at = space > 0 && low - space < 40 ? space + 1 : low;
    range.setStart(p, 0);
    range.setEnd(node, at);
    if (!range.toString().trim() || range.getBoundingClientRect().height < 1) return null;
    range.setStart(node, at);
    range.setEnd(p, p.childNodes.length);
    const rest = p.cloneNode(false);
    rest.append(range.extractContents());
    rest.style.textIndent = '0';
    rest.style.marginTop = '0';
    rest.classList.add('continued');
    return rest;
  }
  return null;
}

// Moves what does not fit on a sheet to the next one, until every sheet is full but not too full.
function breakIntoSheets(root) {
  let section = root.querySelector('section.paperden');
  for (let guard = 0; section && guard < 3000; guard++) {
    const article = section.querySelector(':scope > article');
    const sheet = sheetOf(section);
    if (article) {
      const limit = limitOf(section, sheet);
      const parts = [...article.children];
      const over = parts.findIndex((part) => getComputedStyle(part).position !== 'absolute' && part.getBoundingClientRect().bottom > limit + 0.5 && part.offsetHeight > 0);
      if (over >= 0) {
        const part = parts[over];
        let moved = [];
        const rest = part.tagName === 'TABLE' ? cutTable(part, limit) : part.tagName === 'P' && !part.querySelector('img,svg,table') ? cutParagraph(part, limit) : null;
        if (rest) moved = [rest, ...parts.slice(over + 1)];
        else if (over > 0) moved = parts.slice(over);
        else if (parts.length > 1) moved = parts.slice(1);
        // A heading never stays alone at the bottom.
        if (!rest && over > 1 && /heading/i.test(parts[over - 1].className) && moved.length) moved.unshift(parts[over - 1]);
        const words = moved.some((m) => m.textContent.trim() || m.querySelector('img,svg'));
        if (moved.length && words) {
          const next = nextSheet(section, article);
          moved[0].style.marginTop = '0'; // Word drops the space above the first line of a new page.
          next.querySelector(':scope > article').append(...moved);
        } else {
          for (const m of moved) m.remove();
        }
      }
    }
    section.style.height = `${sheet.height}px`;
    section.style.minHeight = '0';
    section = section.nextElementSibling;
  }
}

// Page numbers in Word are fields. The renderer leaves the number of the last save, the same on every sheet.
function numberSheets(root) {
  const all = [...root.querySelectorAll('section.paperden')];
  all.forEach((section, i) => {
    for (const spot of section.querySelectorAll('[data-field="PAGE"]')) spot.textContent = i + 1;
    for (const spot of section.querySelectorAll('[data-field="NUMPAGES"]')) spot.textContent = all.length;
  });
}

const W = 'http://schemas.openxmlformats.org/wordprocessingml/2006/main';
const kids = (node, name) => [...node.children].filter((c) => c.localName === name && c.namespaceURI === W);
const kid = (node, name) => node && kids(node, name)[0];
const val = (node) => node && node.getAttributeNS(W, 'val');
const isOn = (node) => !!node && !['0', 'false', 'off'].includes(val(node));

// What the renderer does not work out by itself is written into the file before it is drawn.
class Styles {
  constructor(xml) {
    this.xml = xml;
    this.byId = new Map();
    this.normal = null;
    for (const style of xml ? xml.getElementsByTagNameNS(W, 'style') : []) {
      const id = style.getAttributeNS(W, 'styleId');
      this.byId.set(id, style);
      if (style.getAttributeNS(W, 'type') === 'paragraph' && ['1', 'true'].includes(style.getAttributeNS(W, 'default'))) this.normal = id;
    }
  }

  // Looks for a paragraph setting in a style and in the styles it is based on.
  find(id, name) {
    for (let depth = 0; id && depth < 12; depth++) {
      const style = this.byId.get(id);
      if (!style) return null;
      const found = kid(kid(style, 'pPr') || style, name);
      if (found && found.parentNode.localName === 'pPr') return found;
      id = val(kid(style, 'basedOn'));
    }
    return null;
  }
}

// Word keeps a second letter size and weight for Urdu and Arabic letters.
function prepareRtlRuns(xml, styles) {
  const defaults = styles.xml && styles.xml.getElementsByTagNameNS(W, 'rPrDefault')[0];
  const look = (rPr, style, name) => {
    const own = kid(rPr, name);
    if (own) return own;
    for (let id = style, depth = 0; id && depth < 12; depth++) {
      const found = kid(kid(styles.byId.get(id), 'rPr'), name);
      if (found) return found;
      id = val(kid(styles.byId.get(id), 'basedOn'));
    }
    return kid(kid(defaults, 'rPr'), name);
  };
  for (const r of xml.getElementsByTagNameNS(W, 'r')) {
    const rPr = kid(r, 'rPr');
    if (!rPr || !(isOn(kid(rPr, 'rtl')) || isOn(kid(rPr, 'cs')))) continue;
    let p = r.parentNode;
    while (p && p.localName !== 'p') p = p.parentNode;
    const style = val(kid(kid(p, 'pPr'), 'pStyle')) || styles.normal;
    for (const [plain, twin] of [['sz', 'szCs'], ['b', 'bCs'], ['i', 'iCs']]) {
      const found = look(rPr, style, twin);
      const old = kid(rPr, plain);
      if (old) old.remove();
      const copy = xml.createElementNS(W, `w:${plain}`);
      copy.setAttributeNS(W, 'w:val', plain === 'sz' ? val(found) || '20' : isOn(found) ? '1' : '0');
      rPr.append(copy);
    }
  }
}

let tight = new Set();

function prepareParagraphs(xml, styles) {
  for (const p of [...xml.getElementsByTagNameNS(W, 'p')]) {
    let pPr = kid(p, 'pPr');
    if (!pPr) { pPr = xml.createElementNS(W, 'w:pPr'); p.prepend(pPr); }
    let pStyle = kid(pPr, 'pStyle');
    if (!pStyle && styles.normal) {
      pStyle = xml.createElementNS(W, 'w:pStyle');
      pStyle.setAttributeNS(W, 'w:val', styles.normal);
      pPr.prepend(pStyle);
    }
    const style = val(pStyle);
    // A list that comes from the style: say it on the paragraph, so the indent is used too.
    if (!kid(pPr, 'numPr')) {
      const list = styles.find(style, 'numPr');
      if (list && val(kid(list, 'numId')) && val(kid(list, 'numId')) !== '0') {
        const copy = xml.importNode(list, true);
        if (!kid(copy, 'ilvl')) {
          const level = xml.createElementNS(W, 'w:ilvl');
          level.setAttributeNS(W, 'w:val', '0');
          copy.prepend(level);
        }
        pStyle ? pStyle.after(copy) : pPr.prepend(copy);
      }
    }
    // An empty line is as high as the letters that would stand in it.
    if (![...p.children].some((c) => c !== pPr && !/^(bookmark|proofErr)/.test(c.localName))) {
      const run = xml.createElementNS(W, 'w:r');
      const mark = kid(pPr, 'rPr');
      if (mark) run.append(mark.cloneNode(true));
      const t = xml.createElementNS(W, 'w:t');
      t.textContent = '\uE002';
      run.append(t);
      p.append(run);
    }
    if (isOn(kid(pPr, 'contextualSpacing') || styles.find(style, 'contextualSpacing')) && style) tight.add(style);
  }
}

// Old files say the table look as one number.
function prepareTables(xml) {
  const bits = { firstRow: 0x20, lastRow: 0x40, firstColumn: 0x80, lastColumn: 0x100, noHBand: 0x200, noVBand: 0x400 };
  for (const look of xml.getElementsByTagNameNS(W, 'tblLook')) {
    const number = parseInt(val(look), 16);
    if (Number.isNaN(number)) continue;
    for (const [name, bit] of Object.entries(bits)) {
      if (!look.hasAttributeNS(W, name)) look.setAttributeNS(W, `w:${name}`, number & bit ? '1' : '0');
    }
  }
}

// Page numbers are fields. They get a sign, so they can be found after drawing.
function markFields(xml) {
  const signOf = (field) => (/\bNUMPAGES\b/.test(field) ? '\uE001' : /\bPAGE\b/.test(field) ? '\uE000' : null);
  for (const simple of [...xml.getElementsByTagNameNS(W, 'fldSimple')]) {
    const sign = signOf(simple.getAttributeNS(W, 'instr') || '');
    [...simple.getElementsByTagNameNS(W, 't')].forEach((t, i) => { if (sign) t.textContent = i ? '' : sign; });
  }
  let field = null, shown = false, written = false;
  for (const run of [...xml.getElementsByTagNameNS(W, 'r')]) {
    const kind = [...run.getElementsByTagNameNS(W, 'fldChar')].map((c) => c.getAttributeNS(W, 'fldCharType'))[0];
    if (kind === 'begin') { field = ''; shown = false; written = false; continue; }
    if (field === null) continue;
    if (kind === 'separate') { shown = true; continue; }
    if (kind === 'end') { field = null; continue; }
    for (const code of run.getElementsByTagNameNS(W, 'instrText')) field += code.textContent;
    const sign = signOf(field);
    if (shown && sign) for (const t of run.getElementsByTagNameNS(W, 't')) { t.textContent = written ? '' : sign; written = true; }
  }
}

async function prepare(data) {
  const zip = await JSZip.loadAsync(data);
  const read = async (name) => (zip.file(name) ? new DOMParser().parseFromString(await zip.file(name).async('string'), 'application/xml') : null);
  const main = Object.keys(zip.files).find((name) => /^word\/document\d*\.xml$/.test(name));
  if (!main) throw new Error('not a Word file');
  const styles = new Styles(await read('word/styles.xml'));
  tight = new Set();
  for (const name of Object.keys(zip.files)) {
    const edge = /^word\/(header|footer)\d*\.xml$/.test(name);
    if (!edge && name !== main && !/^word\/(footnotes|endnotes)\.xml$/.test(name)) continue;
    const xml = await read(name);
    prepareParagraphs(xml, styles);
    prepareRtlRuns(xml, styles);
    prepareTables(xml);
    if (edge) markFields(xml);
    zip.file(name, new XMLSerializer().serializeToString(xml));
  }
  return zip.generateAsync({ type: 'blob' });
}

// Word counts line spacing in natural lines of the font, CSS in letter sizes.
const NATURAL = [[/carlito|calibri|aptos/i, 1.2207], [/cambria/i, 1.1724], [/arial|helvetica|times|liberation/i, 1.1499]];

function setLineSpacing(root) {
  const change = (text) => text.replace(/line-height:\s*([\d.]+)\s*(;|$)/g, 'line-height: calc($1 * var(--natural, 1.2))$2');
  // The renderer gives the default style to every paragraph, also to styles that are not based on it.
  for (const sheet of root.querySelectorAll('style')) sheet.textContent = change(sheet.textContent).replaceAll('.paperden p, p.', 'p.');
  for (const p of root.querySelectorAll('p')) {
    const style = p.getAttribute('style');
    if (style && /line-height/.test(style)) p.setAttribute('style', change(style));
    const letter = [...p.querySelectorAll('span')].find((span) => span.textContent.trim() && !span.querySelector('span')) || p.querySelector('span') || p;
    const font = getComputedStyle(letter).fontFamily;
    const known = NATURAL.find(([name]) => name.test(font.split(',')[0]));
    if (known) p.style.setProperty('--natural', known[1]);
    p.style.fontFamily = font;
    // Lines are measured in the size of the biggest letters, not of the empty paragraph around them.
    let size = 0;
    for (const span of p.querySelectorAll('span')) if (span.textContent.trim()) size = Math.max(size, px(getComputedStyle(span).fontSize));
    if (size) p.style.fontSize = `${size}px`;
    if (p.textContent === '\uE002') {
      p.style.minHeight = getComputedStyle(p).lineHeight;
      p.replaceChildren();
    }
  }
}

// The number or bullet stands in the space that Word leaves for it.
function setListSigns(root) {
  for (const p of root.querySelectorAll('p[class*="paperden-num-"]')) {
    const back = -px(getComputedStyle(p).textIndent);
    if (back > 0) p.style.setProperty('--hang', `${back}px`);
  }
}

// Which rows and columns are first, last or striped. Files not made by Word leave this out.
function setTableLook(root) {
  for (const table of root.querySelectorAll('table')) {
    const has = (name) => table.classList.contains(name);
    const rows = [...table.rows];
    if (rows.some((row) => /-row/.test(row.className) || [...row.cells].some((cell) => /-(row|col)/.test(cell.className)))) continue;
    const head = has('first-row') ? 1 : 0;
    rows.forEach((row, i) => {
      if (head && i === 0) row.classList.add('first-row');
      else if (has('last-row') && i === rows.length - 1) row.classList.add('last-row');
      else if (!has('no-hband')) row.classList.add((i - head) % 2 ? 'even-row' : 'odd-row');
      const side = has('first-col') ? 1 : 0;
      [...row.cells].forEach((cell, k) => {
        if (side && k === 0) cell.classList.add('first-col');
        else if (has('last-col') && k === row.cells.length - 1) cell.classList.add('last-col');
        else if (!has('no-vband')) cell.classList.add((k - side) % 2 ? 'even-col' : 'odd-col');
      });
    });
  }
}

// "No space between paragraphs of the same style", as in most lists.
function setTightLists(root) {
  const names = new Set([...tight].map((id) => `paperden_${id.replace(/[ .]+/g, '-').replace(/[&]+/g, 'and').toLowerCase()}`));
  const styleOf = (p) => [...p.classList].find((name) => names.has(name));
  for (const p of root.querySelectorAll('p')) {
    const next = p.nextElementSibling;
    if (next && next.tagName === 'P' && styleOf(p) && styleOf(p) === styleOf(next)) { p.style.marginBottom = '0'; next.style.marginTop = '0'; }
  }
}

function findFields(root) {
  const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT);
  const found = [];
  while (walker.nextNode()) if (/[\uE000\uE001]/.test(walker.currentNode.data)) found.push(walker.currentNode);
  for (const node of found) {
    const spot = document.createElement('span');
    spot.dataset.field = node.data.includes('\uE001') ? 'NUMPAGES' : 'PAGE';
    node.replaceWith(spot);
  }
}

// Right-to-left paragraphs: Word says it with a mark that the renderer does not always pass on.
function setDirections(root) {
  const rtl = /[\u0590-\u08FF\uFB1D-\uFDFF\uFE70-\uFEFC]/g, ltr = /[A-Za-z\u00C0-\u024F]/g;
  for (const p of root.querySelectorAll('p')) {
    if (p.dir) continue;
    const text = p.textContent;
    const many = (text.match(rtl) || []).length;
    if (many && many > (text.match(ltr) || []).length) p.dir = 'rtl';
  }
}

// Consecutive sheets of the same size are printed together. Gives back [{width, height, first, last}].
function groups(root) {
  const result = [];
  [...root.querySelectorAll('section.paperden')].forEach((section, i) => {
    const width = section.offsetWidth, height = section.offsetHeight;
    const last = result[result.length - 1];
    if (last && Math.abs(last.width - width) < 2 && Math.abs(last.height - height) < 2) last.last = i;
    else result.push({ width, height, first: i, last: i });
  });
  return result;
}

function showOnly(first, last) {
  const all = document.querySelectorAll('section.paperden');
  all.forEach((section, i) => { section.hidden = i < first || i > last; });
  const shown = all[first];
  document.getElementById('sheet').textContent = `@page { size: ${shown.offsetWidth}px ${shown.offsetHeight}px; margin: 0 }`;
  return true;
}

async function layOut(address) {
  useFonts();
  const answer = await fetch(address);
  const data = await prepare(await answer.blob());
  const paper = document.getElementById('paper');
  await docx.renderAsync(data, paper, null, {
    className: 'paperden', inWrapper: true, breakPages: true, ignoreLastRenderedPageBreak: true,
    renderHeaders: true, renderFooters: true, renderFootnotes: true, renderEndnotes: true,
    useBase64URL: true, experimental: true, trimXmlDeclaration: true, renderComments: false,
  });
  findFields(paper);
  setDirections(paper);
  setTableLook(paper);
  setLineSpacing(paper);
  setTightLists(paper);
  setListSigns(paper);
  await document.fonts.ready;
  await Promise.all([...document.images].map((image) => image.decode().catch(() => null)));
  breakIntoSheets(paper);
  numberSheets(paper);
  return groups(paper);
}

window.start = (address) => layOut(address).then(
  (made) => JSON.stringify({ groups: made }),
  (error) => JSON.stringify({ error: String(error && error.message || error) }),
);
