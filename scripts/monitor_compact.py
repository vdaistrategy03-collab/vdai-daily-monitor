"""Translate the researcher's short, per-query observations into the audited evidence schema."""
from __future__ import annotations
import re
from urllib.parse import urlsplit
from monitor_store import canonical,load,now,FMT,entries,write

def build_rows(plan,tasks):
    checks={c["id"]:c for c in plan["checks"]}
    snapshots={s["url"]:s for s in plan["source_snapshots"]}
    feed_items=entries(plan)
    rows=[]
    for t in tasks:
        c=checks.get(t['id'],{})
        kind=t.get("mode",t["kind"])
        if kind=="search":
            for query in t["required_queries"]:
                rows.append(("Q",t["id"],query))
        elif kind=="entry":
            e=feed_items[t["id"]]
            rows.append(("E",t["id"],e["title"]))
        elif kind=="source":
            for url in t.get('source_urls') or c['source_urls']:
                s=snapshots[url]
                rows.append(("S",t["id"],url,s["status"],s["title"][:100],str(s["error"])[:72],
                             c["bucket"],c["window"]))
        elif kind=="feed_fallback":
            rows.append(("F",t["id"],t['url'],t['window']))
        else:
            return []
    return rows

def urls(text):
    return [u for u in text.split() if u.startswith(('https://','http://')) and urlsplit(u).netloc]

def align_excerpt(snapshot,review):
    """Store an exact copy only when the submitted words match a unique passage."""
    if snapshot.get("status")!="success" or not snapshot.get("text_path"):
        return
    submitted=" ".join(review["excerpt"].split())
    if not 12<=len(submitted)<=600:
        return
    body=load(snapshot["text_path"])
    if len(submitted)<20:
        # Short final clauses are common in Chinese regulations. Only a completed
        # full review may include the original immediately preceding article number.
        if review.get("full_review") and body.count(submitted)==1:
            start=body.index(submitted)
            article=re.search(r"第[一二三四五六七八九十百千〇零0-9]+条\s*$",body[max(0,start-28):start])
            if article:
                review.update(submitted_excerpt=review["excerpt"],excerpt=article[0]+submitted)
        return
    if submitted in body:
        return
    # HTML extraction often separates a closing period or parenthesis from a link.
    # Keep digits, token order and signs unchanged. Reject ambiguous matches.
    pieces=re.split(r"(\s+|[.,;:!?。])",submitted)
    pattern="".join(r"[\)\]]? " if p==" " else " ?"+re.escape(p) if p in ".,;:!?。" and p else re.escape(p)
                    for p in pieces)
    hit=re.search(pattern,body)
    if hit and len(hit[0])>=20 and not re.search(pattern,body[hit.end():]):
        review.update(submitted_excerpt=review["excerpt"],excerpt=hit[0])

def decode(plan,tasks,ev,path):
    """This parser cannot grant trace proof. The independent PowerShell validator checks that."""
    if not path.is_file():
        return
    table=build_rows(plan,tasks)
    if not table:
        return
    checks={c["id"]:c for c in plan["checks"]}
    by_id={t['id']:t for t in tasks}
    snapshots={s['url']:s for s in plan['source_snapshots']}
    feed_items=entries(plan)
    stamp=now().strftime(FMT)
    candidates={canonical(c["url"]):c for c in ev["discovery_candidates"]}
    def candidate(u,title,date,fact,level):
        if not urls(u) or len(urls(u))!=1 or not title or not fact:
            return
        checked=level in ('official','major_media') and date not in ('-','','unknown','미확인')
        key=canonical(u)
        if key in candidates and (not checked or candidates[key].get('decision')=='include'):
            return
        candidates[key]=dict(url=u,title=title,published_at=date if date!='-' else '미확인',
              event_date='미확인',decision='include' if checked else 'unverified',reason=fact,tv_path=fact,
              basis_urls=[u],verification=level if checked else 'unverified',verification_urls=[u] if checked else [],
              reason_code='new' if checked else 'pending_verification',compared_facts='')
    rows={}
    errors=[]
    for i,line in enumerate(load(path).splitlines()):
        if not line.strip():
            continue
        try:
            parts=[part.strip() for part in line.strip().strip('\ufeff').split('|')]
            if parts[0]=='C':
                if len(parts)!=6:
                    raise ValueError("candidate")
                candidate(*parts[1:])
                continue
            n=int(parts[0])
            if not 1<=n<=len(table):
                raise ValueError("index")
            if len(parts)>4 and parts[1] in ("S","W") and table[n-1][0]=="S":
                # The original page title itself may contain a vertical bar.
                excerpt,assessment=line.split('|',2)[2].rsplit('|',1)
                parts=parts[:2]+[excerpt.strip(),assessment.strip()]
            if len(parts)>3 and table[n-1][0] in ("Q","E"):
                parts=parts[:2]+[" | ".join(parts[2:])]
            # A document excerpt and an alternate search can be recorded for one URL.
            # Keep the latest of each, so an alternate does not overwrite the excerpt.
            category='alternate' if parts[1] in ('G','B','A') and table[n-1][0] in ('S','F') else 'record'
            rows[(n,category)]=parts[1:]
        except (IndexError,ValueError):
            errors.append(i+1)
    prior_entries={i for g in ev["feed_triage"] for i in g["entry_ids"]}
    coverage={}
    for (n,category),values in rows.items():
        kind,key,field,*_=table[n-1]
        t=by_id[key]
        if not values or not values[-1]:
            errors.append(n)
            continue
        if kind=="E":
            if len(values)!=2 or key in prior_entries:
                continue
            decision={'O':'out_of_scope','P':'pure_promotion','C':'candidate'}.get(values[0])
            e=feed_items[key]
            if not decision or (decision=='candidate' and not e['url']):
                continue
            if decision=='candidate':
                candidate(e['url'],e['title'],str(e.get('published') or '-'),values[1],'unverified')
            ev['feed_triage'].append(dict(entry_ids=[key],decision=decision,reason=values[1],
                 candidate_urls=[e['url']] if decision=='candidate' else [],duplicate_of=''))
            prior_entries.add(key)
            continue
        row=dict(plan_id=key,check_id=key,bucket=t['bucket'],window=t['window'],search_window=t['window'],
                 checked_at_kst=stamp,result=values[-1],status="success")
        if kind=="Q" and len(values)==2:
            row.update(mode="search",query_or_url=field,result_urls=urls(values[0]))
            coverage[(key,field)]=row
        if kind in ("F","S") and values[0] in ('A','G','B') and len(values) in (4,5):
            query,links,why=values[1],values[2],values[-1]
            inspected=urls(links)
            if not query:
                continue
            ev['fallbacks'].append(dict(source_url=field,plan_id=key,retry_start_kst=t['window'].split('~')[0],
                         window_end_kst=plan['run_end_kst'],query_or_url=query,result_urls=inspected,
                         result=why,resolved=False,alternate_finished=values[0] in ('B','G')))
            if kind=='F' and values[0]=='A' and inspected:
                row.update(mode="search",feed_id=key,status="fallback_success",query_or_url=query,result_urls=inspected)
                coverage[(key,field)]=row
        if kind=='S' and values[0] in ('S','W','B') and len(values) in (3,5):
            if values[0]=='B':
                if len(values)!=5 or not urls(values[2]):
                    continue
                review=dict(url=field,fallback_query=values[1],excerpt=values[3],assessment=values[4])
                if snapshots[field]["status"]=="success":
                    original=rows.get((n,'record'),[])
                    if len(original)!=3 or original[0] not in ('S','W'):
                        continue
                    review=dict(url=field,excerpt=original[1],assessment=original[-1]+" / "+values[4],
                        fallback_query=values[1],alternate_excerpt=values[3],full_review=original[0]=='W')
                links=urls(values[2])
                row["status"]="fallback_success"
            else:
                if len(values)!=3 or snapshots[field]["status"]!="success":
                    continue
                if (n,'alternate') in rows:
                    continue
                review=dict(url=field,excerpt=values[1],assessment=values[2],full_review=values[0]=="W")
                links=[field]
            align_excerpt(snapshots[field],review)
            if len(review["excerpt"])<20:
                continue
            row.update(mode='source',query_or_url=field,result_urls=links,source_reviews=[review])
            coverage[(key,field)]=row
    ev['coverage'].extend(coverage.values())
    ev['discovery_candidates']=list(candidates.values())
    if errors:
        write(path.parent/'notes_errors.json',dict(lines=errors))
