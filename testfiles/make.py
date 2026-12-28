"""Test PDFs for Paperden. Made by a real browser and by PDF libraries, so the text layer is like in real files."""
import subprocess, sys, pathlib, random
import fitz, pypdf
from PIL import Image, ImageDraw, ImageFont, ImageFilter
sys.stdout.reconfigure(encoding='utf-8')
here = pathlib.Path(__file__).parent; src = here / 'src'; src.mkdir(exist_ok=True)
CHROME = r'C:\Program Files\Google\Chrome\Application\chrome.exe'
def chrome(name, html):
    page = src / f'{name}.html'; page.write_text(html, 'utf-8')
    subprocess.run([CHROME, '--headless', '--disable-gpu', '--no-pdf-header-footer', '--generate-pdf-document-outline',
                    f'--user-data-dir={src / "profile"}', f'--print-to-pdf={here / (name + ".pdf")}', page.as_uri()],
                   check=True, capture_output=True, timeout=60)
topics = ['Beams', 'Arches', 'Cables', 'Trusses', 'Piers', 'Joints', 'Wind', 'Loads', 'Steel', 'Concrete', 'Repair', 'Inspection']
sent = ['A bridge carries its own weight before it carries anything else.', 'The deck passes the load to the beams, and the beams pass it to the piers.',
 'Every joint must be able to move a little, because steel grows when it is warm and shrinks when it is cold.',
 'Engineers check the bolts by hand, one after the other, and write each result into a table.',
 'Dr. Khan measured a movement of 3.5 mm at noon and 1.2 mm at night, i.e. less than half.',
 'A small crack is not a danger by itself; it becomes one when nobody looks at it again.',
 'Is a longer bridge always weaker? No. The shape matters more than the length.',
 'Water that stays on the deck does more harm than traffic, so good drainage is worth its price.']
random.seed(4)
def para(n=6): return '<p>' + ' '.join(random.choice(sent) for _ in range(n)) + '</p>'
body = '<h1>How Bridges Work</h1><p><a href="https://example.com/">example.com</a></p>'
for i, t in enumerate(topics):
    body += f'<section><h2>{i+1}. {t}</h2>' + para() + para(5) + '<ul>' + ''.join(f'<li>{random.choice(sent)}</li>' for _ in range(3)) + '</ul>' + para(7) + para(6) + '</section>'
css = '<style>@page{size:A4;margin:22mm}body{font:12pt/1.45 Georgia,serif;text-align:justify;hyphens:auto}h1{font-size:28pt}h2{font-size:18pt}section{break-before:page}</style>'
chrome('How bridges work', f'<!doctype html><html lang="en"><meta charset="utf-8"><title>How Bridges Work</title>{css}<body>{body}')
ur = ['پل سب سے پہلے اپنا وزن اٹھاتا ہے، پھر گاڑیوں کا۔', 'انجینئر ہر جوڑ کو ہاتھ سے دیکھتے ہیں اور نتیجہ لکھ لیتے ہیں۔',
      'گرمی میں لوہا پھیلتا ہے اور سردی میں سکڑتا ہے، اس لیے تھوڑی جگہ چھوڑی جاتی ہے۔', 'کیا لمبا پل ہمیشہ کمزور ہوتا ہے؟ نہیں، شکل زیادہ اہم ہے۔',
      'کرایہ 25 تاریخ کو ادا کیا جائے گا۔']
ubody = '<h1>پل کیسے کام کرتا ہے</h1>' + ''.join('<p>' + ' '.join(random.choice(ur) for _ in range(5)) + '</p>' for _ in range(14))
chrome('پل کی کتاب', f'<!doctype html><html lang="ur" dir="rtl"><meta charset="utf-8"><title>پل</title><style>@page{{size:A4;margin:22mm}}body{{font:14pt/1.9 "Segoe UI",Arial}}</style><body>{ubody}')
two = ''.join(para(5) for _ in range(12))
chrome('Two columns', f'<!doctype html><html lang="en"><meta charset="utf-8"><title>Two columns</title><style>@page{{size:A4;margin:18mm}}body{{font:10.5pt/1.4 Arial;columns:2;column-gap:10mm}}h1{{column-span:all}}</style><body><h1>Two Columns</h1>{two}')
font = ImageFont.truetype(r'C:\Windows\Fonts\georgia.ttf', 40)
scans = []
for k in range(3):
    im = Image.new('RGB', (1240, 1754), (226, 221, 208)); d = ImageDraw.Draw(im)
    for y in range(14): d.text((110, 150 + y * 90), random.choice(sent)[:52], font=font, fill=(45, 45, 60))
    shade = Image.linear_gradient('L').resize(im.size); im = Image.composite(im, Image.new('RGB', im.size, (150, 146, 138)), shade.point(lambda v: 110 + v // 2)).filter(ImageFilter.GaussianBlur(.7))
    p = src / f'scan{k}.jpg'; im.save(p, quality=82); scans.append(p)
doc = fitz.open()
for p in scans:
    pg = doc.new_page(width=595, height=842); pg.insert_image(pg.rect, filename=str(p))
doc.save(here / 'Scanned receipt.pdf'); doc.close()
r = pypdf.PdfReader(here / 'Two columns.pdf'); w = pypdf.PdfWriter(clone_from=r); w.encrypt('bridge7', algorithm='AES-256'); w.write(here / 'Locked agreement.pdf')
b = (here / 'Two columns.pdf').read_bytes(); (here / 'Damaged file.pdf').write_bytes(b[: len(b) // 3]); (here / 'Not a pdf.pdf').write_bytes(b'hello, this is only text')
big = fitz.open(); one = fitz.open(here / 'How bridges work.pdf')
for _ in range(50): big.insert_pdf(one)
big.save(here / 'Large manual with a very long file name that needs two lines on the phone.pdf'); big.close()
for f in sorted(here.glob('*.pdf')):
    try: n = fitz.open(f).page_count
    except Exception as e: n = type(e).__name__
    print(f'{f.stat().st_size/1024:9.0f} KB  pages {n}  {f.name}')
