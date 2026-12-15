"""Page-level original reviews for the weekly and monthly regulatory corpus."""
import hashlib
import json
import re
from collections import defaultdict
from monitor_store import load,read,write,digest,source_version,now,FMT,task_key,canonical

SIZE=10800

def slices(document):
    start=0
    while start<len(document):
        end=min(start+SIZE,len(document))
        if end<len(document):
            pos=document.rfind(" ",end-500,end)
            if pos>start:
                end=pos+1
            if len(document)-end<100:
                end-=120
        yield start,end
        start=end

def page_key(version,offset,end):
    return hashlib.sha256(json.dumps([version,offset,end]).encode("utf-8")).hexdigest()

def passage(body,quote):
    quote=" ".join(quote.split()).strip('“”"')
    # CJK effective dates are sometimes shorter than the minimum excerpt length.
    # Preserve a unique literal anchor and the adjacent text from this very page.
    if (12<=len(quote)<20 and re.search(r"[\u3040-\u30ff\u3400-\u9fff\uac00-\ud7a3]",quote)
            and body.count(quote)==1):
        start=body.index(quote)
        return body[max(0,start-32):start+len(quote)+12].strip() if len(body.strip())>=20 else ""
    if not 20<=len(quote)<=500:
        return ""
    if quote in body:
        return quote
    # Only whitespace inserted by displaying a long line is optional.
    words=re.split(r"\s+",quote)
    if max(map(len,words))<4:
        return ""
    m=re.search(r" ?".join(map(re.escape,words)),body)
    return m[0] if m and len(m[0])>=20 else ""

class OriginalQueue:
    def __init__(self,lane,pending):
        self.lane=lane
        self.chunks={}
        self.texts={}
        self.reviews={}
        self.originals=defaultdict(list)
        self.owners=defaultdict(list)
        self.committed=set()
        if lane.name!="regulation":
            return
        checks={c["id"]:c for c in lane.plan["checks"]}
        sources={s["url"]:s for s in lane.plan["source_snapshots"]}
        due={canonical(f["url"]) for f in lane.plan.get("followups",[]) if f["due_kst"]<=lane.plan["run_end_kst"]}
        lane.db.execute("""CREATE TABLE IF NOT EXISTS original_pages(
                    key TEXT PRIMARY KEY,record TEXT NOT NULL)""")
        for t in pending:
            if t.get("mode")!="source" or "_full_" not in t["bucket"]:
                continue
            c=checks[t["id"]]
            for url in (t.get("source_urls") or c.get("source_urls",[])):
                s=sources[url]
                if s["status"]!="success":
                    continue
                self.owners[url].append(c)
                if url in self.texts:
                    continue
                body=load(s["text_path"])
                if len(body)<20:
                    continue
                if digest(s["text_path"])!=s["text_sha256"]:
                    raise ValueError("Changed source body: "+url)
                version=[url,s["text_sha256"],source_version(s),
                    s["sha256"] if s["title"]=="PDF original document" else ""]
                if canonical(url) in due:
                    version.append(lane.plan["run_end_kst"])
                self.texts[url]=body
                for begin,end in slices(body):
                    key=page_key(version,begin,end)
                    self.originals[url].append(key)
                    self.chunks[key]=dict(kind="original",id=key,bucket=c["bucket"],url=url,begin=begin,end=end,
                                          title=s["title"][:70],length=len(body),text_sha256=s["text_sha256"])
                    item=lane.db.execute("SELECT record FROM original_pages WHERE key=?",(key,)).fetchone()
                    if item:
                        saved=json.loads(item[0])
                        if (saved["excerpt"] in body[begin:end] and len(saved["excerpt"])>=20 and saved["assessment"]
                                and saved["begin"]==begin and saved["end"]==end and saved["kind"] in ("R","L")):
                            self.reviews[key]=saved
        self.reused=len(self.reviews)
        for old in sorted((lane.folder/"reading").glob("*/assignments.json")):
            if (old.parent/"imported").exists():
                continue
            assigned=read(old)
            if all(t["id"] in self.chunks for t in assigned):
                self.import_pages(old.parent,assigned)
        self.record()

    def record(self):
        if not self.chunks:
            return
        write(self.lane.folder/"original_progress.json",dict(total=len(self.chunks),reviewed=len(self.reviews),
              reused=self.reused,documents=len(self.originals),remaining=len(self.chunks)-len(self.reviews),
              links=sum(1 for v in self.reviews.values() if v["kind"]=="L"),updated=now().isoformat()))

    def next_batch(self,busy):
        if not self.chunks:
            return []
        attempts=dict(self.lane.db.execute("SELECT key,n FROM attempts WHERE stamp=? AND lane=?",
                                            (self.lane.stamp,self.lane.name)))
        eligible=[t for k,t in self.chunks.items() if k not in self.reviews and task_key(t) not in busy
                   and attempts.get(task_key(t),0)<2]
        eligible.sort(key=lambda t:(attempts.get(task_key(t),0),t["length"],t["url"],t["begin"]))
        return eligible[:12]

    def holds(self,t):
        for u in t.get("source_urls",[]):
            if any(key not in self.reviews for key in self.originals.get(u,[])):
                return True
        return False

    def run(self,folder,tasks,number,seconds):
        from monitor_day import stage
        write(folder/"assignments.json",tasks)
        rows={}
        for i,t in enumerate(tasks,1):
            filename=f"page_{i:02d}.txt"
            page=self.texts[t["url"]][t["begin"]:t["end"]]
            # Preserve all characters, including the last paragraph.
            write(folder/filename,"\n".join(page[j:j+128] for j in range(0,len(page),128)))
            rows[str(i)]=dict(file=filename,url=t["url"],title=t["title"],start=t["begin"],end=t["end"],length=t["length"])
        manifest=folder/"pages.json"
        write(manifest,dict(rows=rows,output=str(folder/"notes.txt"),window_end=self.lane.plan["run_end_kst"]))
        prompt=(f"Read the assigned original review packet {manifest} first, then docs/review_originals.md. "
                f"All page files are in {folder}. Review every assigned page separately in full. "
                "Do not repeat any web search. Write only notes.txt in this work folder. "
                f"Time budget {seconds} seconds. Reply CHECKPOINT after saving all results.")
        return stage(folder,self.lane.stamp,"pass",seconds+15,attempt=number,model=self.lane.day.model,
                     seconds=seconds,prompt=prompt,compact=True)

    def import_pages(self,folder,tasks):
        path=folder/"notes.txt"
        if not path.exists():
            return
        with self.lane.db:
            for line in load(path).splitlines():
                parts=[v.strip() for v in line.split("|",3)]
                if len(parts)!=4 or not parts[0].isdigit() or parts[1] not in ("R","L") or not parts[3]:
                    continue
                idx=int(parts[0])-1
                if not 0<=idx<len(tasks):
                    continue
                t=tasks[idx]
                text=self.texts[t["url"]][t["begin"]:t["end"]]
                excerpt=passage(text,parts[2])
                if not excerpt:
                    continue
                item=dict(kind=parts[1],excerpt=excerpt,assessment=parts[3],begin=t["begin"],end=t["end"],
                          reviewed=now().strftime(FMT),origin=str(path))
                if parts[2]!=excerpt:
                    item["submitted_excerpt"]=parts[2]
                self.lane.db.execute("INSERT OR REPLACE INTO original_pages VALUES(?,?)",
                                     (t["id"],json.dumps(item,ensure_ascii=False)))
                self.reviews[t["id"]]=item
        write(folder/"imported",now().isoformat())
        self.record()

    def apply(self):
        """A full review needs all contiguous ranges and a confirmed original, never a search page."""
        from monitor_day import merge_part
        updates=[]
        tasks=[]
        for url,keys in self.originals.items():
            if url in self.committed or any(k not in self.reviews for k in keys):
                continue
            reviews=[self.reviews[k] for k in keys]
            if any(r["kind"]!="R" for r in reviews):
                continue
            if reviews[0]["begin"] or reviews[-1]["end"]!=len(self.texts[url]) or any(
               a["end"]!=b["begin"] for a,b in zip(reviews,reviews[1:])):
                raise ValueError("Noncontiguous regulatory review")
            for r in reviews:
                page=self.texts[url][r["begin"]:r["end"]]
                r["utf16_length"]=len(page.encode("utf-16-le"))//2
            assessment=" / ".join(r["assessment"] for r in reviews)
            review=dict(url=url,full_review=True,excerpt=reviews[0]["excerpt"],assessment=assessment,
                        text_sha256=self.chunks[keys[0]]["text_sha256"],page_reviews=reviews)
            for c in self.owners[url]:
                tasks.append(dict(kind="check",mode="source",id=c["id"]))
                updates.append(dict(plan_id=c["id"],check_id=c["id"],bucket=c["bucket"],mode="source",status="success",
                               window=c["window"],search_window=c["window"],checked_at_kst=now().strftime(FMT),
                               query_or_url=url,result_urls=[url],result=f"수집 원문 {len(reviews)}개 구간 전체 검토. "+assessment[:320],
                               source_reviews=[review]))
            self.committed.add(url)
        if updates:
            ev=read(self.lane.evidence)
            merge_part(ev,dict(coverage=updates,feed_triage=[],discovery_candidates=[],fallbacks=[],followups=[]),tasks)
            write(self.lane.evidence,ev)
        return bool(updates)
