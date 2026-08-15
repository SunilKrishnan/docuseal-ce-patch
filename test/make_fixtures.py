#!/usr/bin/env python3
"""Generate synthetic fixture PDFs for smoke.sh (needs pypdf >= 4).

  plain.pdf     3 pages, no form fields          -> endpoint returns fields: []
  with_sig.pdf  3 pages + /Sig widget on last     -> one 'signature' field on page index 2
  long40.pdf    40 pages + /Sig widget on last    -> exercises lazy preview rendering

The signature widget is a real AcroForm /Sig field with the Required flag
(/Ff bit 2) set: FindAcroFields maps it to type 'signature', required: true. Text is drawn with the base-14 Helvetica font via a raw
content stream, so no extra libraries are required.
"""
import sys, os
from pypdf import PdfWriter
from pypdf.generic import (ArrayObject, DictionaryObject, NameObject, NumberObject,
                           FloatObject, TextStringObject, DecodedStreamObject)

W, H = 595, 842  # A4 points

def text_page(writer, lines):
    page = writer.add_blank_page(width=W, height=H)
    font = DictionaryObject({NameObject('/Type'): NameObject('/Font'), NameObject('/Subtype'): NameObject('/Type1'),
                             NameObject('/BaseFont'): NameObject('/Helvetica')})
    page[NameObject('/Resources')] = DictionaryObject({NameObject('/Font'): DictionaryObject({NameObject('/F1'): writer._add_object(font)})})
    y = H - 72
    ops = ['BT', '/F1 12 Tf']
    for ln in lines:
        safe = ln.replace('\\', '\\\\').replace('(', '\\(').replace(')', '\\)')
        ops.append(f'1 0 0 1 72 {y} Tm ({safe}) Tj'); y -= 18
    ops.append('ET')
    stream = DecodedStreamObject(); stream.set_data('\n'.join(ops).encode('latin-1'))
    page[NameObject('/Contents')] = writer._add_object(stream)
    return page

def add_sig_widget(writer, page, name='Signature', rect=(72, 120, 300, 200)):
    field = DictionaryObject({
        NameObject('/Type'): NameObject('/Annot'), NameObject('/Subtype'): NameObject('/Widget'),
        NameObject('/FT'): NameObject('/Sig'), NameObject('/T'): TextStringObject(name),
        NameObject('/Rect'): ArrayObject([FloatObject(v) for v in rect]),
        NameObject('/F'): NumberObject(4), NameObject('/Ff'): NumberObject(2),  # Ff bit 2 = Required -> DocuSeal required: true
        NameObject('/P'): page.indirect_reference,
    })
    ref = writer._add_object(field)
    annots = page.get('/Annots'); 
    if annots is None:
        page[NameObject('/Annots')] = ArrayObject([ref])
    else:
        annots.append(ref)
    root = writer._root_object
    acro = root.get('/AcroForm')
    if acro is None:
        acro = DictionaryObject({NameObject('/Fields'): ArrayObject()}); root[NameObject('/AcroForm')] = writer._add_object(acro)
    else:
        acro = acro.get_object()
    acro['/Fields'].append(ref)

def build(path, pages, sig):
    w = PdfWriter()
    last = None
    for i in range(pages):
        lines = [f'docuseal-ce-patch fixture - page {i+1} of {pages}', '', 'This is synthetic text used only to test POST /api/templates/pdf.']
        if i == pages - 1 and sig:
            lines += ['', '', 'Signature page: the box below is a real PDF /Sig form field.', 'DocuSeal should detect it as a required signature field.']
        last = text_page(w, lines)
    if sig:
        add_sig_widget(w, last)
    with open(path, 'wb') as fh: w.write(fh)
    print('wrote', path, os.path.getsize(path), 'bytes')

if __name__ == '__main__':
    out = sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(__file__), 'fixtures')
    os.makedirs(out, exist_ok=True)
    build(os.path.join(out, 'plain.pdf'), 3, False)
    build(os.path.join(out, 'with_sig.pdf'), 3, True)
    build(os.path.join(out, 'long40.pdf'), 40, True)
