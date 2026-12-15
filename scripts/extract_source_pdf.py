import sys
import hashlib
import os
from pathlib import Path

def sha(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream,"sha256").hexdigest()

dest=Path(sys.argv[2])
if len(sys.argv)>3:
    cache=Path(sys.argv[3])
    cache.mkdir(parents=True,exist_ok=True)
    key=sha(Path(sys.argv[1]))+"-"+sha(Path(__file__))[:16]
    textpath=cache/(key+".txt")
    stamp=cache/(key+".sha256")
    if textpath.is_file() and stamp.is_file():
        data=textpath.read_bytes()
        if hashlib.sha256(data).hexdigest()==stamp.read_text(encoding="ascii"):
            dest.write_bytes(data)
            print("verified identical PDF")
            sys.exit(0)
from pypdf import PdfReader
reader = PdfReader(sys.argv[1])
pages=[]
for page in reader.pages:
    value=page.extract_text() or ''
    # Only skip an objectively blank page with no content stream or annotations.
    if not value.strip() and not page.get("/Annots") and page.get("/Contents") is None:
        continue
    pages.append(value)
if not pages or any(len(page.strip()) < 20 for page in pages):
    raise RuntimeError('PDF contains empty/scanned pages; full review/OCR fallback required')
text = ' '.join((' '.join(pages)).split())
if len(text) < 80:
    raise RuntimeError('PDF body too short; fallback required')
dest.write_text(text, encoding='utf-8')
if len(sys.argv)>3:
    for path,data in ((textpath,dest.read_bytes()),(stamp,sha(dest).encode("ascii"))):
        tmp=path.with_suffix(path.suffix+"."+str(os.getpid())+".tmp")
        tmp.write_bytes(data)
        os.replace(tmp,path)
print(len(pages))
