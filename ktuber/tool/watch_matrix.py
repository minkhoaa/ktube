import argparse
import json
import re
from collections import Counter
from pathlib import Path

from watch_stress import (
    cases,
    checked_profile,
    controls,
    is_final_selection_advancing,
    queue_cases,
    resume_matches,
    score,
    verify,
)


def audit_suite(root, matrix):
    installed = (root / 'apk.txt').read_text().strip()
    match = re.fullmatch(r'([0-9a-f]{64})\s+/[^\n]+/base\.apk', installed)
    if not match:
        raise ValueError(f'{root}: missing or ambiguous installed APK identity')
    plan = json.loads((root / 'plan.json').read_text())
    expected = {f'1-{name}': sum(isinstance(a, tuple) for a in actions)
                for name, (_, actions, _) in matrix.items()}
    actual = {p.parent.name for p in root.glob('*/trial.json')}
    if plan != expected or actual != set(expected) or any(root.glob('*/incomplete.json')):
        raise ValueError(f'{root}: expected a complete, single-pass suite with no interrupted trials')
    outcomes = Counter()
    totals = Counter(cases=len(matrix), selections=sum(expected.values()))
    for name, (_, actions, _) in matrix.items():
        folder = root / f'1-{name}'
        trial = json.loads((folder / 'trial.json').read_text())
        if trial.get('recorded') or (folder / 'screen.mp4').exists():
            raise ValueError(f'{folder}: recording must be scored separately')
        if (trial['actions'] != [list(a) if isinstance(a, tuple) else a for a in actions]
                or len(trial['windows']) != expected[folder.name]):
            raise ValueError(f'{folder}: actions or release windows differ from plan')
        data = score(trial, (folder / 'events.log').read_text().splitlines())
        rows = data['taps']
        outcomes.update(row['result'] for row in rows)
        passed = verify(name, data)
        progress = is_final_selection_advancing(data)
        totals['successful_cases'] += passed
        totals['advancing_final'] += progress
        totals['advancing_with_title'] += progress and data['session_matches'] is True
        totals['successful_with_title'] += passed and data['session_matches'] is True
        totals['final_stalled'] += rows[-1]['result'] in ('PASS', 'SLOW') and not rows[-1]['advanced']
        totals['final_error'] += data['session_state'] == 'ERROR'
        totals['final_missing'] += rows[-1]['result'] == 'NO_SELECTION'
        totals['final_title_checked'] += data['session_matches'] is not None
        totals['final_title_matched'] += data['session_matches'] is True
        totals['cases_with_errors'] += bool(data['errors'])
        totals['cases_with_extra_events'] += bool(data['extras'])
        resume = resume_matches(name, rows)
        totals['resume_checked'] += resume is not None
        totals['resume_matched'] += resume is True
        for row in rows:
            totals['selected'] += 'video' in row
            totals['dispatched'] += row.get('start') is not None
            if row['result'] in ('PASS', 'SLOW'):
                timely = row['result'] == 'PASS'
                totals['measured'] += 1
                totals['timely_with_progress'] += timely and row['advanced']
                totals['native_timely_raster_slow'] += not timely and max(row['ttff'], int(row['playing_ms'])) <= 200
                if row['decoded'] is not None:
                    key = 'predecoded' if row['decoded'] else 'not_predecoded'
                    totals[key] += 1
                    totals[key + '_timely'] += timely
                if row['hit'] is False:
                    totals['manifest_miss'] += 1
                    totals['manifest_miss_timely'] += timely
            if row.get('expected'):
                totals['fixed_targets'] += 1
                totals['fixed_matched'] += row.get('video') == row['expected']
    return match[1], totals, outcomes


def audit_matrix(default, control, queue):
    totals, outcomes = Counter(), Counter()
    suites = {}
    apk = None
    profile = None
    for name, root, matrix in [('default', default, cases()), ('controls', control, controls()),
                               ('queue', queue, queue_cases())]:
        digest, counts, results = audit_suite(root, matrix)
        if apk is not None and digest != apk:
            raise ValueError(f'{root}: different installed APK')
        settings = checked_profile(root)
        if apk is not None and settings != profile:
            raise ValueError(f'{root}: different or unverified network shaping')
        apk, profile = digest, settings
        totals.update(counts)
        outcomes.update(results)
        suites[name] = {**counts, 'results': results}
    return {'apk_sha256': apk, 'emulator_network': profile, **totals, 'results': outcomes, 'suites': suites}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ('default', 'controls', 'queue'):
        parser.add_argument(name, type=Path)
    args = parser.parse_args()
    try:
        summary = audit_matrix(args.default, args.controls, args.queue)
    except (OSError, KeyError, TypeError, ValueError, IndexError) as error:
        parser.error(str(error))
    print(json.dumps(summary, indent=2))
    if summary['successful_cases'] != summary['cases']:
        raise SystemExit(1)


if __name__ == '__main__':
    main()
