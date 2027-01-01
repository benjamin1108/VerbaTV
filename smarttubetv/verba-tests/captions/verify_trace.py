"""Verify a complete, local Android caption decision trace. Emits no transcript or settings."""
import argparse
import hashlib
import json
import re
import sys
from pathlib import Path


class Problem(ValueError):
    """A fixed diagnostic string, never data read from the input."""


def require(ok, message):
    if not ok:
        raise Problem(message)


def digest(rows):
    return hashlib.sha256(json.dumps(rows, ensure_ascii=False, separators=(',', ':')).encode()).hexdigest()


def user_message(request):
    obj = json.loads(request)
    if 'contents' in obj:
        return obj['contents'][0]['parts'][0]['text']
    return next(m['content'] for m in obj['messages'] if m['role'] == 'user')


def audit(events):
    require(events and events[-1]['stage'] == 'decision', 'missing decision')
    decision = events[-1]
    caches = [e for e in events if e['stage'] == 'cache']
    require(len(caches) == 1 and sum(e['stage'] == 'decision' for e in events) == 1,
            'need one cache snapshot and one decision')
    cues = caches[0]['cues']
    require(cues, 'empty snapshot')
    drafts = [r[4] for r in cues]
    local = sum(t is not None for t in drafts)
    for i, row in enumerate(cues):
        require(len(row) == 6 and all(type(x) is int for x in row[:3]) and row[0] == i
                and 0 <= row[1] < row[2] and (i == 0 or row[1] >= cues[i-1][1])
                and isinstance(row[3], str) and row[3].strip(), 'invalid source identity')
    requests = tokens_in = tokens_out = cached = unknown = lookups = 0
    first = None
    for e in events:
        if e['stage'] == 'patch-cache':
            lookups += 1
            continue
        if e['stage'] not in ('draft', 'diagnosis', 'candidate', 'patch'):
            continue
        if e.get('request') or e.get('http', 0):
            requests += 1
            u = e.get('usage') or {}
            if 'prompt_tokens' in u and 'completion_tokens' in u:
                tokens_in += u['prompt_tokens']
                tokens_out += u['completion_tokens']
                cached += u.get('prompt_tokens_details', {}).get('cached_tokens', 0)
            elif 'promptTokenCount' in u and 'candidatesTokenCount' in u:
                tokens_in += u['promptTokenCount']
                tokens_out += u['candidatesTokenCount'] + u.get('thoughtsTokenCount', 0)
                cached += u.get('cachedContentTokenCount', 0)
            else:
                unknown += 1
        if e['stage'] == 'draft':
            for row in e['rows']:
                if row[5] is None:
                    continue
                ix = row[0]
                require(type(ix) is int and 0 <= ix < len(cues) and drafts[ix] is None, 'draft collision')
                drafts[ix] = row[5]
        elif first is None and e.get('request'):
            first = user_message(e['request'])
    require(all(isinstance(t, str) and t.strip() for t in drafts), 'draft not complete')
    pairs = [r[:4] + [drafts[i]] for i, r in enumerate(cues)]
    version = None
    if first:
        sent = [json.loads(row) for row in first.splitlines() if re.match(r'^\[\d+,', row)]
        require(pairs == sent, 'submitted transcript does not match the snapshot')
        found = re.findall(r'^version: ([0-9a-f]{12})$', first, re.MULTILINE)
        require(len(found) == 1, 'missing or ambiguous revision')
        version = found[0]
    require(bool(decision['cacheHit']) == (lookups == 1) and lookups <= 1, 'invalid cache path')
    effective = list(drafts)
    changed = []
    if decision['committed']:
        delta = decision['delta']
        require(not decision['error'] and (decision['cacheHit'] or version == delta['version']),
                'commit after error or stale input')
        require(re.fullmatch('[0-9a-f]{12}', delta['version']), 'invalid revision')
        require(not decision['cacheHit'] or first is None, 'cache hit also ran review')
        require(len(delta['edits']) <= min(96, max(2, len(cues)//3)), 'too many edits')
        for row in delta['edits']:
            require(type(row) is list and len(row) == 3, 'bad edit')
            ix, reason, text = row
            require(type(ix) is int and 0 <= ix < len(cues) and (not changed or ix > changed[-1])
                    and reason in ('repeat', 'meaning', 'missing', 'alignment', 'term')
                    and isinstance(text, str) and text.strip() and text != drafts[ix], 'invalid or duplicate edit')
            changed.append(ix)
            effective[ix] = text
        result = 'edited' if changed else 'unchanged'
    else:
        require(not decision.get('stored') and not decision.get('cacheHit') and 'delta' not in decision
                and decision['error'], 'rejected batch published a result')
        result = 'rollback'
    require(0 <= cached <= tokens_in, 'invalid counters')
    return dict(cues=len(cues), cached_drafts=local, requests=requests, without_usage=unknown,
                input_tokens=tokens_in, cache_tokens=cached, output_tokens=tokens_out,
                source_sha256=digest([r[:4] for r in pairs]), pairs_sha256=digest(pairs),
                effective_sha256=digest([r[:4]+[effective[i]] for i,r in enumerate(pairs)]),
                review_cached=decision['cacheHit'], saved=decision['stored'], result=result, changed=changed)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('trace', type=Path)
    args = parser.parse_args()
    try:
        with args.trace.open(encoding='utf-8') as stream:
            print(json.dumps(audit([json.loads(s) for s in stream if s.strip()]), indent=2))
    except Problem as problem:
        sys.exit(str(problem))
    except (OSError, ValueError, KeyError, IndexError, TypeError, AttributeError, StopIteration, RecursionError):
        sys.exit('Cannot read a complete decision trace')
