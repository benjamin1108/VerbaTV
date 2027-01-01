import copy
import json
import unittest
from verify_trace import audit, Problem


def cold():
    pair = [0, 150, 1900, 'It is time.', '早上好']
    version = "8325efde0976"
    prompt = 'All paired rows [ID,startMs,endMs,English,draft]:\n' + json.dumps(
        pair, ensure_ascii=False) + '\nversion: ' + version + '\n'
    return [
        {'stage': 'source', 'cues': [[150, 1900, 'It is time.']]},
        {'stage': 'cache', 'cues': [pair[:4] + [None, None]]},
        {'stage': 'draft', 'rows': [[0, 1, 305, pair[4], 'draft', pair[4]]],
         'http': 200, 'usage': {'prompt_tokens': 67, 'completion_tokens': 6}},
        {'stage': 'patch', 'http': 200, 'error': '', 'request': json.dumps(
            {'messages': [{'role': 'user', 'content': prompt}]})},
        {'stage': 'decision', 'committed': True, 'cacheHit': False, 'stored': True,
         'error': '', 'delta': {'version': version, 'edits': [[0, 'meaning', '时间到了']]}}
    ]


class TraceChecks(unittest.TestCase):
    def test_original_and_cache(self):
        cold_report = audit(cold())
        self.assertEqual([0], cold_report['changed'])
        self.assertEqual(2, cold_report['requests'])
        self.assertEqual(1, cold_report['without_usage'])
        self.assertNotIn('时间到了', str(cold_report))
        events = cold()
        events[1]['cues'][0][4] = '早上好'
        events[-1]['cacheHit'] = True
        warm = audit(events[:2] + [{'stage': 'patch-cache', 'http': 0}] + events[-1:])
        self.assertEqual(0, warm['requests'])
        for key in ('source_sha256', 'pairs_sha256', 'effective_sha256'):
            self.assertEqual(cold_report[key], warm[key])

    def test_silent_drift(self):
        for change in ('time', 'empty', 'double', 'stale', 'missing', 'wrong-id', 'cache', 'partial'):
            events = copy.deepcopy(cold())
            if change == 'time':
                events[1]['cues'][0][1] += 1
            elif change == 'empty':
                events[2]['rows'][0][-1] = ''
            elif change == 'double':
                events[-1]['delta']['edits'] *= 2
            elif change == 'stale':
                events[-1]['delta']['version'] = '666666666666'
            elif change == 'missing':
                del events[2]
            elif change == 'wrong-id':
                events[-1]['delta']['edits'][0][0] = 4
            elif change == 'cache':
                events[-1]['cacheHit'] = True
            else:
                events[-1]['committed'] = False
            with self.subTest(change=change), self.assertRaises(Problem):
                audit(events)

    def test_rejection(self):
        events = cold()
        events[-1] = dict(stage='decision', committed=False, cacheHit=False, stored=False, error='scope')
        summary = audit(events)
        self.assertEqual('rollback', summary['result'])
        self.assertEqual([], summary['changed'])


if __name__ == '__main__':
    unittest.main()
