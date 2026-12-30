import argparse
import csv
import json
import re
import subprocess
import time
import uuid
from bisect import bisect_right
from collections import Counter
from pathlib import Path

PKG = 'com.ktuber.ktuber'
ACTIVITY = f'am start -n {PKG}/.MainActivity'
PLAYLIST = (ACTIVITY + ' -a android.intent.action.VIEW -d '
            'https://www.youtube.com/playlist?list=PL4o29bINVT4EG_y-k5jGoOu3-Am8Nvi10')
BACK = 'input keyevent 4'
CLOSE = 'input tap 1017 2120'
FLICK = 'input swipe 530 1840 530 510 450'
HOME = 'input keyevent 3'
OFF = 'svc wifi disable'
ON = 'svc wifi enable'
SEARCH = ['input tap 1013 138', 1200, 'input text son%stung%smtp; input keyevent 66',
          3000, 'input tap 320 273']
A, B, S = (540, 680), (540, 1985), (540, 1490)
P, Q, R, F = (200, 1350), (200, 1580), (200, 1815), (200, 2040)
PLAYLIST_IDS = {P: 'ko70cExuzZM', Q: 'suAR1PYFNYA', R: 'q3zqJs7JUCQ', F: 'HwQnW_ZRKhc'}
SESSION_TITLES = {
    PLAYLIST_IDS[P]: 'Taylor Swift - The Fate of Ophelia (Official Music Video)',
    PLAYLIST_IDS[Q]: 'Dua Lipa - Houdini (Official Music Video)',
    PLAYLIST_IDS[R]: 'Taylor Swift - Fortnight (feat. Post Malone) (Official Music Video)',
    PLAYLIST_IDS[F]: 'Taylor Swift - Eldest Daughter (Lyric Video)',
    '0p316siFeYY': 'SUPERCAR | SON TUNG M-TP | BEHIND THE SCENES',
    'KIvToUOc2Tc': 'SON TUNG M-TP | SUPERCAR | OFFICIAL MUSIC VIDEO',
}
QUEUE_ROWS = [(435, y) for y in (1386, 1552, 1720, 1889)]
NEXT, PREVIOUS = (732, 367), (346, 370)
MINI_NEXT, MINI_PREVIOUS = (906, 2108), (675, 2108)
TARGETS = {**PLAYLIST_IDS, **dict(zip(QUEUE_ROWS, PLAYLIST_IDS.values())),
           NEXT: PLAYLIST_IDS[Q], MINI_NEXT: PLAYLIST_IDS[Q],
           PREVIOUS: PLAYLIST_IDS[P], MINI_PREVIOUS: PLAYLIST_IDS[P],
           (245, 1140): PLAYLIST_IDS[P], (215, 706): PLAYLIST_IDS[P]}


def cases():
    result = {}

    def register_case(name, *actions, network='WIFI', wait=4100):
        result[name] = network, actions, wait

    for net in ['WIFI', 'MOBILE']:
        prefix = 'wifi' if net == 'WIFI' else 'lte'
        for ms in [2300, 2850, 3300, 4000, 5200, 7000]:
            register_case(f'{prefix}-first-{ms}', ms, A, network=net)
        register_case(f'{prefix}-second', 7000, 'snap', B, network=net)
        register_case(f'{prefix}-hold', 6500, 'snap', (540, 680, 70), network=net)
        register_case(f'{prefix}-quick', 6500, 'snap', A, 100, BACK, 100, B, network=net)
        register_case(f'{prefix}-scroll', 6200, FLICK, 70, (540, 820), network=net)
        register_case(f'{prefix}-resume', 6400, 'snap', A, 8500, BACK, 700, CLOSE, 2000, A, network=net)
        register_case(f'{prefix}-playlist', 4000, PLAYLIST, 4900, 'snap', P, 130, BACK, 130, Q,
                      network=net)
        register_case(f'{prefix}-cold', 4000, PLAYLIST, 4800, 'snap', F, 100, BACK, 120, R,
                      network=net)
        register_case(f'{prefix}-search', 5400, *SEARCH, 4200, 'snap', A, 140, BACK, 100, S,
                      network=net)
    for gap in [0, 40, 80, 120, 200, 350, 600, 1500]:
        register_case(f'back-{gap}', 4000, PLAYLIST, 4900, 'snap', P, 120, BACK, gap, Q)
    for gap in [50, 160, 360]:
        register_case(f'aba-{gap}', 4000, PLAYLIST, 4800, 'snap', P, gap, BACK, gap, Q, gap, BACK, gap, P)
        register_case(f'retap-{gap}', 4000, PLAYLIST, 4800, 'snap', P, gap, BACK, gap, P)
    register_case('burst', 4000, PLAYLIST, 5100, 'snap', P, *([130, BACK, 160, Q, 130, BACK, 160, P] * 3))
    register_case('reverse', 4000, PLAYLIST, 5000, 'snap', Q, 120, BACK, 150, P)
    register_case('double', 6000, 'snap', A, 'input tap 540 680')
    register_case('close', 4000, PLAYLIST, 4700, 'snap', F, 70, BACK, 330, CLOSE, 130, Q)
    register_case('expired', 4000, PLAYLIST, 18500, 'snap', P)
    register_case('playlist-all', 4000, PLAYLIST, 4700, 'snap', (245, 1140))
    register_case('playlist-shuffle', 4000, PLAYLIST, 4700, 'snap', (800, 1140))
    register_case('playlist-resume', 4000, PLAYLIST, 4700, 'snap', P, 8500, BACK, 800, CLOSE, 2600, P)
    register_case('related', 4400, PLAYLIST, 4800, 'snap', P, 4500, 'snap', (220, 2200))
    register_case('search-early', 5500, *SEARCH, 650, S)
    register_case('search-second', 5500, *SEARCH, 4300, 'snap', S)
    register_case('search-aba', 5500, *SEARCH, 4300, 'snap', A, 140, BACK, 200, S, 140, BACK, 200, A)
    register_case('search-scroll', 5500, *SEARCH, 4000, FLICK, 120, (540, 900))
    register_case('scroll-stop', 6500, FLICK, 700, 'snap', (540, 820))
    register_case('scroll-many', 6500, FLICK, 80, FLICK, 80, FLICK, 280, (540, 820))
    register_case('shorts-return', 5800, 'input tap 410 2245', 1700, 'input tap 135 2245', 230, A)
    register_case('background', 6000, HOME, 1000, ACTIVITY, 350, A)
    register_case('pip-return', 4000, PLAYLIST, 4500, P, 1100, HOME, 1100, ACTIVITY, 1000, BACK, 400, Q)
    register_case('channel', 6200, 'input tap 79 1020', 4200, 'snap', (220, 995))
    register_case('history', 6200, 'snap', A, 7600, BACK, 700, CLOSE, 600, 'input tap 948 2240',
                  1500, 'snap', (215, 595))
    for net, switch in [('WIFI', OFF), ('MOBILE', ON)]:
        for delay in [0, 500, 3000]:
            register_case(f'switch-{net}-{delay}', 4000, PLAYLIST, 4700, 'snap', switch, delay, P,
                          network=net, wait=6500)
        register_case(f'during-{net}', 4000, PLAYLIST, 4800, 'snap', F, switch, 150, BACK, 250, R,
                      network=net, wait=7000)
    return result


def controls():
    launcher = ACTIVITY + ' -a android.intent.action.MAIN -c android.intent.category.LAUNCHER -f 0x10200000'
    ready = (4250, PLAYLIST, 5100, 'snap')
    result = {}

    def register_control(name, *actions, network='WIFI', wait=4700):
        result[name] = network, actions, wait

    for gap in [0, 40, 80, 120, 200]:
        register_control(f'back-{gap}', *ready, P, 120, BACK, gap, Q)
        register_control(f'held-{gap}', *ready, (*P, 70), 120, BACK, gap, (*Q, 70))
    register_control('no-back', *ready, P, Q)
    register_control('collapse', *ready, P, 1000, 'input tap 73 133', 120, Q)
    register_control('drag', *ready, P, 1100, 'input swipe 510 250 510 1200 250', 330, Q)
    register_control('channel-center', 6200, 'input tap 79 1020', 4200, 'snap', (220, 1180))
    register_control('channel-next', 6200, 'input tap 79 1020', 4200, 'snap', (220, 1430))
    register_control('history-center', *ready, P, 8500, BACK, 800, CLOSE, 700, BACK, 650,
                     'input tap 948 2240', 1800, 'snap', (215, 706))
    register_control('background-ready', 6000, HOME, 1500, launcher, 1500, 'snap', A)
    register_control('pip-ready', *ready, P, 2800, HOME, 2500, 'snap', launcher, 2000, 'snap', BACK, 1150, 'snap', Q)
    register_control('search-scroll-ready', 5350, *SEARCH, 3900, FLICK, 1900, 'snap', (200, 723))
    register_control('scroll-ready', 4250, PLAYLIST, 5200, FLICK, 1800, 'snap', (230, 1230), wait=5000)
    register_control('scroll-many-ready', 4250, PLAYLIST, 4950, FLICK, 170, FLICK, 170, FLICK, 1900,
                     'snap', (230, 1230), wait=5000)
    register_control('lte-playlist-resume', *ready, P, 9200, BACK, 1000, CLOSE, 3000, P, network='MOBILE', wait=9500)
    return result


def queue_cases():
    ready = (4250, PLAYLIST, 5100, 'snap', P)
    sheet = (*ready, 1850, 'input tap 293 1530', 950, 'snap')
    a, b, c, d = QUEUE_ROWS
    result = {}
    for gap in [0, 40, 100, 250, 600]:
        result[f'queue-{gap}'] = 'WIFI', (*sheet, b, gap, a, gap, c), 5500
    result['queue-burst'] = 'WIFI', (*sheet, d, 50, c, 50, b, 50, a, 50, b, 50, c), 6000
    result['queue-mobile'] = 'MOBILE', (*sheet, b, 100, a, 100, c), 7000
    result['queue-repeat'] = 'WIFI', (*sheet, b, 50, b, 50, b), 5500
    for gap in (0, 250):
        result[f'queue-aba-{gap}'] = 'WIFI', (*sheet, b, gap, a), 5500
    result['queue-aba-mobile'] = 'MOBILE', (*sheet, b, 100, a), 7000
    result['watch-next'] = 'WIFI', (*ready, 650, NEXT), 5000
    result['watch-previous'] = 'WIFI', (*ready, 650, NEXT, 650, PREVIOUS), 5000
    result['mini-next'] = 'WIFI', (*ready, 550, BACK, 350, MINI_NEXT), 5000
    result['mini-previous'] = 'WIFI', (*ready, 550, BACK, 350, MINI_NEXT, 650, MINI_PREVIOUS), 5500
    return result


def supplemental_cases():
    result = {}
    for rank, y in enumerate((1260, 1510), 1):
        result[f'channel-videos-{rank}'] = 'WIFI', (
            6200, 'input tap 79 1020', 4200, 'input tap 325 963', 4200, 'snap', (220, y),
        ), 5000
    for network in ['WIFI', 'MOBILE']:
        for rank, point in enumerate((R, F), 3):
            result[f'{network.lower()}-single-{rank}'] = network, (4000, PLAYLIST, 4800, 'snap', point), 6000
    standard = cases()
    for name in ('aba-50', 'burst'):
        result['mobile-' + name] = 'MOBILE', standard[name][1], 7000
    return result


def constrained_cases():
    ready = (4000, PLAYLIST, 25000, 'snap')
    a, b = QUEUE_ROWS[:2]
    return {
        'slow-home': ('MOBILE', (25000, 'snap', A), 15000),
        'slow-primary': ('MOBILE', (*ready, P), 15000),
        'slow-cold': ('MOBILE', (*ready, R), 15000),
        'queue-aba-slow': ('MOBILE', (*ready, P, 12000, 'input tap 293 1530', 950, 'snap', b, 100, a), 15000),
        'slow-burst': ('MOBILE', (*ready, P, *([130, BACK, 160, Q, 130, BACK, 160, P] * 3)), 15000),
    }


def adb(*args, binary=False):
    output = subprocess.check_output(['adb', '-s', 'emulator-5562', *args], timeout=35)
    return output if binary else output.decode(errors='replace').strip()


def shell(command):
    return adb('shell', command)


def emulator_network():
    status = adb('emu', 'network', 'status')
    fields = {}
    for name, unit in [('download speed', 'bits/s'), ('upload speed', 'bits/s'),
                       ('minimum latency', 'ms'), ('maximum latency', 'ms')]:
        match = re.search(re.escape(name) + r':\s*(\d+)\s+' + re.escape(unit), status)
        if not match:
            raise RuntimeError(f'missing emulator network setting: {name}')
        fields[name.replace(' ', '_') + ('_ms' if unit == 'ms' else '_bps')] = int(match[1])
    return fields


def checked_profile(output):
    files = [output / name for name in ('network.json', 'network-end.json', 'apk-end.txt')]
    if not any(p.exists() for p in files):
        return None
    if not all(p.is_file() for p in files):
        raise ValueError(f'{output}: missing APK or network verification')
    profile = json.loads(files[0].read_text())
    if (not profile or profile != json.loads(files[1].read_text())
            or (output / 'apk.txt').read_text().strip() != files[2].read_text().strip()):
        raise ValueError(f'{output}: APK or network shaping changed')
    return profile


def network():
    info = shell('dumpsys connectivity')
    default = re.search(r'Active default network: (\d+)', info)
    if default:
        for line in info.splitlines():
            if 'NetworkAgentInfo{network{' + default[1] + '}' in line and 'CONNECTED' in line:
                return line.split('ni{')[-1].split(' CONNECTED')[0]
    return 'unknown'


def connect(net):
    if network().startswith(net):
        return
    shell(ON if net == 'WIFI' else OFF)
    for _ in range(20):
        time.sleep(1)
        if network().startswith(net):
            return
    raise RuntimeError(f'no {net} connection')


def capture(path):
    path.write_bytes(adb('exec-out', 'screencap', '-p', binary=True))


def play(actions, folder):
    commands, edges = [], []
    count = shots = 0
    for action in (*actions, 'flush'):
        if action in ('flush', 'snap'):
            if commands:
                output = shell('set -e; ' + '; '.join(commands))
                for stamp in re.findall(r'^edge (\d+\.\d+)', output, re.MULTILINE):
                    edges.append(round(float(stamp) * 1000))
                commands.clear()
            if action == 'snap':
                capture(folder / f'before{shots}.png')
                shots += 1
        elif isinstance(action, tuple):
            x, y, *hold = action
            count += 1
            marker = 'read stamp other </proc/uptime; echo edge $stamp'
            commands.extend([marker, (f'input swipe {x} {y} {x} {y} {hold[0]}' if hold
                                      else f'input tap {x} {y}'), marker])
        elif isinstance(action, int):
            commands.append(f'sleep {action / 1000}')
        else:
            commands.append(action)
    if len(edges) != count * 2:
        raise RuntimeError('Missing input timestamp')
    return list(zip(edges[::2], edges[1::2]))


def media_session(dump):
    sessions = []
    ours = False
    for line in dump.splitlines():
        line = line.strip()
        if line.startswith('package='):
            ours = line == 'package=' + PKG
            if ours:
                sessions.append([])
        if ours and ('state=PlaybackState' in line or 'description=' in line):
            sessions[-1].append(line)
    return sessions[0] if len(sessions) == 1 else []


def launched_pids(log, since):
    pattern = r'^\s*(\d+\.\d+)\s+.*am_proc_start:\s*\[\d+,(\d+),\d+,' + re.escape(PKG) + ','
    return [pid for stamp, pid in re.findall(pattern, log, re.MULTILINE) if float(stamp) >= since]


def recording_plan(actions):
    if not actions or not isinstance(actions[-1], tuple):
        raise ValueError('recording needs a final selection')
    if 'snap' in actions:
        cut = len(actions) - actions[::-1].index('snap')
        setup, lead = actions[:cut], 750
    else:
        cut = next((i for i in range(len(actions), 0, -1)
                    if isinstance(actions[i-1], int) and actions[i-1] >= 1500), None)
        if cut is None:
            raise ValueError('no setup wait for recording')
        lead = 1000
        setup = (*actions[:cut-1], actions[cut-1] - lead)
    tail = actions[cut:]
    if sum(a for a in tail if isinstance(a, int)) > 4000:
        raise ValueError('burst too long for a 7s recording')
    return setup, lead, tail


def record_tail(actions, folder):
    setup, lead, tail = recording_plan(actions)
    initial = play(setup, folder)
    remote = f'/sdcard/ktuber-{uuid.uuid4().hex}.mp4'
    command = ['adb', '-s', 'emulator-5562', 'shell', 'screenrecord', '--size', '540x1200',
               '--bit-rate', '5000000', '--time-limit', '7', remote]
    with subprocess.Popen(command) as recorder:
        try:
            time.sleep(lead / 1000)
            if recorder.poll() is not None:
                raise RuntimeError('screenrecord failed before input')
            windows = initial + play(tail, folder)
            if recorder.wait(timeout=12):
                raise RuntimeError('screenrecord failed')
            adb('pull', remote, str(folder / 'screen.mp4'))
            return windows
        finally:
            if recorder.poll() is None:
                recorder.kill()
            shell(f'rm -f {remote}')


def trial(folder, spec, *, record=False):
    net, actions, wait = spec
    connect(net)
    before = network()
    if 'Success' not in shell(f'pm clear {PKG}'):
        raise RuntimeError('pm clear failed')
    since = float(shell('read stamp other </proc/uptime; echo $stamp'))
    shell(f'pm grant {PKG} android.permission.POST_NOTIFICATIONS; {ACTIVITY}')
    if record:
        windows = record_tail(actions, folder)
        earlier = media_session(shell('dumpsys media_session'))
        (folder / 'session-at-record-end.json').write_text(json.dumps(earlier, ensure_ascii=False))
        time.sleep(2)
    else:
        windows = play(actions, folder)
        time.sleep(wait / 1000)
    capture(folder / 'end.png')
    pid = shell(f'pidof {PKG} || true').split()
    media = media_session(shell('dumpsys media_session'))
    initial = launched_pids(adb('logcat', '-d', '-b', 'events', '-v', 'monotonic', '-s', 'am_proc_start:I'), since)
    lines = []
    for proc in dict.fromkeys(initial + pid):
        log = adb('logcat', '-d', '-b', 'main', '-b', 'crash', '-v', 'monotonic', '--pid=' + proc)
        lines.extend(line for line in log.splitlines() if re.search(
            r'KTUBER_|FATAL EXCEPTION|Fatal signal| E (flutter|Ktuber)|Watch standby unavailable|Standby error|HTTP 403/410', line))
    (folder / 'events.log').write_text('\n'.join(lines))
    raw = {'windows': windows, 'actions': actions, 'network': [before, network()], 'recorded': record,
           'session': media, 'pid': pid, 'initial_pid': initial, 'since': since}
    if record:
        raw['recording_session'] = earlier
    (folder / 'trial.json').write_text(json.dumps(raw, indent=2, ensure_ascii=False))
    return score(raw, lines)


def release_matches(windows, events):
    taps = sorted(t for t, e in events.items() if 'WATCH_TAP' in e)
    def build_match_count_table(intervals, stamps):
        table = [[0] * (len(stamps) + 1)]
        for left, right in intervals:
            prev, row = table[-1], [0]
            for j, stamp in enumerate(stamps):
                hit = left <= stamp <= right + 10
                row.append(max(prev[j+1], row[j], prev[j] + hit))
            table.append(row)
        return table

    pre = build_match_count_table(windows, taps)
    post = build_match_count_table(windows[::-1], taps[::-1])
    best = pre[-1][-1]
    result = []
    for i, (left, right) in enumerate(windows):
        before, after = pre[i], post[len(windows)-i-1][::-1]
        choices = [t for j, t in enumerate(taps) if left <= t <= right + 10
                   and before[j] + 1 + after[j+1] == best]
        optional = any(a + b == best for a, b in zip(before, after))
        result.append(None if len(choices) > 1 or (choices and optional) else choices)
    return result


def session_evidence(session, title):
    states = [s for s in session if s.startswith('state=')]
    status = re.search(r'\bstate=([A-Z_]+)\(', states[0]) if len(states) == 1 else None
    titles = [s.split('description=', 1)[1] for s in session if 'description=' in s]
    matches = None if title is None else len(titles) == 1 and (
        titles[0] == title or titles[0].startswith(title + ', '))
    return status[1] if status else None, matches, titles


STRUCTURED_RELIABILITY_TAGS = {
    'EXTRACT_ATTEMPT',
    'SOURCE_ATTEMPT',
    'LOAD_FAILURE',
    'RECOVERY_ATTEMPT',
    'RECOVERY_CONFIRMED',
    'PLAYBACK_STALLED',
    'TERMINAL_ERROR',
    'PLAYBACK_CANCELLED',
}

MAX_CONTINUOUS_PROGRESS_STEP_MS = 5000


def _parse_int(value):
    try:
        return int(value)
    except (TypeError, ValueError):
        return None


def _is_continuous_progress(progress, discontinuities):
    if not progress:
        return False
    start = _parse_int(progress.get('fromMs'))
    end = _parse_int(progress.get('toMs'))
    if start is None or end is None:
        return False
    delta = end - start
    if delta < 250:
        return False
    if str(progress.get('discontinuity', '')).lower() == 'true':
        return False
    elapsed = _parse_int(progress.get('elapsedMs'))
    if elapsed is not None:
        if delta > max(2500, max(elapsed, 1) * 4 + 1500):
            return False
    elif delta > MAX_CONTINUOUS_PROGRESS_STEP_MS:
        return False
    for disc in discontinuities:
        d_from = _parse_int(disc.get('fromMs'))
        d_to = _parse_int(disc.get('toMs'))
        if d_from is None or d_to is None:
            continue
        if d_to > start and d_from < end:
            return False
    return True


def score(raw, lines):
    events = {}
    errors = []
    refreshes = 0
    response_codes = []
    structured_by_generation = {}
    discontinuities_by_generation = {}
    scenario_structured_events = []
    earliest = raw['windows'][0][0]
    actions = raw.get('actions', [])
    points = [tuple(a[:2]) for a in actions if isinstance(a, (tuple, list))]
    for line in lines:
        when = re.match(r'^\s*(\d+\.\d+)\s', line)
        if when and float(when[1]) < raw.get('since', 0):
            continue
        if re.search('FATAL EXCEPTION|Fatal signal| E (flutter|Ktuber)', line):
            errors.append(line)
        if 'HTTP 403/410 on slot=main ' in line and 'refreshing manifest once' in line:
            refreshes += 1
        if code := re.search(r'E KtuberMedia3Engine: .*Response code: (\d{3})\b', line):
            response_codes.append(code[1])
        tag = re.search(r'KTUBER_(\w+): (.*)', line)
        if not tag:
            continue
        name, body = tag.groups()
        if name in STRUCTURED_RELIABILITY_TAGS:
            try:
                payload = json.loads(body)
            except json.JSONDecodeError:
                continue
            if not isinstance(payload, dict):
                continue
            if payload.get('slot') not in (None, 'main'):
                continue
            record = {'event': name, **payload}
            scenario_structured_events.append(record)
            gen = _parse_int(payload.get('playGeneration'))
            if gen is not None and gen > 0:
                structured_by_generation.setdefault(gen, []).append(record)
            if name == 'RECOVERY_ATTEMPT':
                refreshes += 1
            if name in ('LOAD_FAILURE', 'TERMINAL_ERROR'):
                http_code = _parse_int(payload.get('httpStatus'))
                if http_code is not None:
                    response_codes.append(str(http_code))
            continue
        if name == 'DISCONTINUITY':
            data = dict(re.findall(r'(\w+)=(\S+)', body))
            gen = _parse_int(data.get('generation'))
            if gen is not None and gen > 0:
                discontinuities_by_generation.setdefault(gen, []).append(data)
            stamp = _parse_int(data.get('tapMs'))
            if stamp is not None and (stamp >= earliest or 'since' in raw):
                events.setdefault(stamp, {}).setdefault('DISCONTINUITIES', []).append(data)
            continue
        if name == 'TTFF':
            data = json.loads(body)
            if not data.get('hasTouch') or data.get('slot') != 'main':
                continue
            stamp = data['T1_Tap']
        else:
            data = dict(re.findall(r'(\w+)=(\S+)', body))
            if ('tapMs' not in data or (name.endswith('_RASTER') and data.get('phase') != 'playing')
                    or (name.endswith('_RASTER_MISS') and data.get('playing') == 'false')):
                continue
            stamp = int(data['tapMs'])
        if stamp < earliest and 'since' not in raw:
            continue
        group = events.setdefault(stamp, {})
        if name in group:
            group['duplicate'] = True
        group[name] = data
    releases = sorted(stamp for stamp, group in events.items()
                      if group.get('WATCH_TAP', {}).get('matched') == 'true')
    rows = []
    tap_discontinuities = []
    last_generation = -1
    for index, matches in enumerate(release_matches(raw['windows'], events)):
        point = points[index] if index < len(points) else None
        expected = TARGETS.get(point) if PLAYLIST in actions else None
        surface = 'MINI' if point in (MINI_NEXT, MINI_PREVIOUS) else 'WATCH'
        if matches is None or len(matches) != 1:
            rows.append({'result': 'NO_SELECTION' if matches == [] else 'AMBIGUOUS',
                         'expected': expected, 'surface': surface})
            tap_discontinuities.append([])
            continue
        tap = matches[0]
        e = events.pop(tap)
        vid = e['WATCH_TAP']['videoId']
        discontinuities = list(e.pop('DISCONTINUITIES', ()))
        ttff, frame = e.get('TTFF', {}), e.get(surface + '_RASTER', {})
        replay = e.get('WATCH_REPLAY')
        rewound = replay is not None and replay.get('rewound') == 'true'
        start = e.get('WATCH_START', {}).get('startMs')
        us = int(frame.get('tapToRasterUs', -1))
        generation = int(frame.get('generation', -1))
        inferred_generation = (
            _parse_int(frame.get('generation'))
            or _parse_int(ttff.get('playGeneration'))
            or _parse_int(e.get('PLAYING', {}).get('generation'))
            or _parse_int(e.get('ADVANCING', {}).get('generation'))
            or _parse_int(e.get('WATCH_START', {}).get('generation'))
        )
        if 'duplicate' in e or any(
            isinstance(record, dict) and record.get('videoId') != vid
            for record in e.values()
        ):
            result = 'MISMATCH'
        elif expected and expected != vid:
            result = 'WRONG_SELECTION'
        elif e['WATCH_TAP']['matched'] != 'true':
            result = 'UNMATCHED'
        elif 'WATCH_START' not in e:
            result = 'NOT_DISPATCHED'
        elif not ttff or 'PLAYING' not in e or us < 0:
            result = 'NO_FRAME'
        elif replay and (replay.get('generation') != frame.get('generation') or start != '0'
                         or (not rewound and ttff.get('preDecodedHit') is not False)
                         or (rewound and replay.get('inPlace') != 'false') or int(replay.get('fromMs', 0)) <= 0):
            result = 'MISMATCH'
        elif generation <= last_generation or surface + '_RASTER_MISS' in e:
            result = 'MISMATCH'
        elif us < 1000 * max(ttff['ttffMs'], int(e['PLAYING']['tapToPlayingMs'])):
            result = 'CLOCK_ERROR'
        else:
            result = 'PASS' if us <= 200000 else 'SLOW'
        last_generation = max(last_generation, generation)
        progress = e.get('ADVANCING', {})
        all_disc = list(discontinuities)
        if inferred_generation in discontinuities_by_generation:
            for d in discontinuities_by_generation[inferred_generation]:
                if d not in all_disc:
                    all_disc.append(d)
        continuous = _is_continuous_progress(progress, all_disc)
        rows.append({
            'result': result, 'expected': expected, 'video': vid, 'tap': tap, 'us': us,
            'generation': frame.get('generation'),
            'attributed_generation': inferred_generation,
            'surface': surface,
            'ttff': ttff.get('ttffMs'), 'decoded': ttff.get('preDecodedHit'),
            'hit': ttff.get('manifestCacheHit'), 'provider': ttff.get('sourceProvider'),
            'start': start,
            'replay': ('rewound' if rewound else 'in_place' if replay.get('inPlace') == 'true'
                       else 'returned') if replay else None,
            'replay_from_ms': replay.get('fromMs') if replay else None,
            'advanced': continuous,
            'continuous_progress': continuous,
            'discontinuities': len(all_disc) or (_parse_int(ttff.get('discontinuityCount')) or 0),
            'playing_ms': e.get('PLAYING', {}).get('tapToPlayingMs'),
            'from_ms': progress.get('fromMs'), 'to_ms': progress.get('toMs'),
            'retries': ttff.get('retryCount'), 'recovered403': ttff.get('recovered403'),
            'source_attempt_id': _parse_int(ttff.get('sourceAttemptId')),
            'tap_to_build_us': frame.get('tapToBuildUs'), 'build_us': frame.get('buildUs'),
            'queue_us': frame.get('queueUs'), 'raster_us': frame.get('rasterUs'),
        })
        tap_discontinuities.append(all_disc)

    claimed_generations = {
        row['attributed_generation']
        for row in rows
        if row.get('attributed_generation') is not None
    }
    sorted_gens = sorted(structured_by_generation)
    for idx, row in enumerate(rows):
        if 'tap' not in row:
            continue
        gen = row.get('attributed_generation')
        if gen is None and row.get('video'):
            lower = max(
                (r['attributed_generation'] for r in rows[:idx]
                 if r.get('attributed_generation') is not None),
                default=0,
            )
            upper = min(
                (r['attributed_generation'] for r in rows[idx + 1:]
                 if r.get('attributed_generation') is not None),
                default=None,
            )
            for candidate in sorted_gens:
                if candidate in claimed_generations or candidate <= lower:
                    continue
                if upper is not None and candidate >= upper:
                    break
                evts = structured_by_generation[candidate]
                if any(ev.get('videoId') == row['video'] for ev in evts):
                    gen = candidate
                    row['attributed_generation'] = candidate
                    claimed_generations.add(candidate)
                    break
        gen_events = structured_by_generation.get(gen, []) if gen is not None else []
        attempts = sorted({
            aid for ev in gen_events
            if (aid := _parse_int(ev.get('sourceAttemptId'))) is not None and aid > 0
        })
        if not attempts and row.get('source_attempt_id'):
            attempts = [row['source_attempt_id']]
        attempt_http = []
        load_failures = 0
        recovery_attempts = 0
        recovery_confirmed = None
        cancelled = False
        terminal_error = None
        failure_stage = None
        attempt_client = None
        attempt_presentation = None
        attempt_lifecycle = None
        for ev in gen_events:
            ev_name = ev['event']
            if ev.get('clientUsed'):
                attempt_client = ev.get('clientUsed')
            if ev.get('presentationType'):
                attempt_presentation = ev.get('presentationType')
            if ev.get('resolvedLifecycle'):
                attempt_lifecycle = ev.get('resolvedLifecycle')
            if ev_name == 'LOAD_FAILURE':
                load_failures += 1
                code = _parse_int(ev.get('httpStatus'))
                if code is not None:
                    attempt_http.append(str(code))
            elif ev_name == 'RECOVERY_ATTEMPT':
                recovery_attempts += 1
                if recovery_confirmed is None:
                    recovery_confirmed = False
            elif ev_name == 'RECOVERY_CONFIRMED':
                recovery_confirmed = True
            elif ev_name == 'PLAYBACK_CANCELLED':
                cancelled = True
            elif ev_name == 'TERMINAL_ERROR':
                terminal_error = ev.get('errorCode') or ev.get('media3ErrorCode') or ev.get('playabilityStatus')
                failure_stage = ev.get('failureStage')
                code = _parse_int(ev.get('httpStatus'))
                if code is not None and (not attempt_http or attempt_http[-1] != str(code)):
                    attempt_http.append(str(code))
        row.update({
            'source_attempts': len(attempts),
            'load_failures': load_failures,
            'attempt_http_codes': '|'.join(attempt_http),
            'http_attribution': 'generation' if gen_events else 'none',
            'recovery_attempts': recovery_attempts,
            'recovery_confirmed': recovery_confirmed,
            'cancelled': cancelled,
            'terminal_error': terminal_error,
            'failure_stage': failure_stage,
            'attempt_client': attempt_client,
            'attempt_presentation': attempt_presentation,
            'attempt_lifecycle': attempt_lifecycle,
        })

    for row in rows:
        if 'tap' not in row:
            continue
        next_index = bisect_right(releases, row['tap'])
        if next_index < len(releases):
            later = releases[next_index]
            row['next_tap'] = later
            if row['result'] == 'NOT_DISPATCHED':
                row['result'] = 'REPLACED_BEFORE_START'
            elif row['result'] == 'NO_FRAME':
                row['result'] = 'REPLACED_BEFORE_FRAME'
            elif row['result'] in ('PASS', 'SLOW') and row['us'] >= (later - row['tap']) * 1000:
                row['result'] = 'AFTER_NEXT_TAP'
    title = SESSION_TITLES.get(rows[-1]['expected'] or rows[-1].get('video'))
    session_state, matches, titles = session_evidence(raw['session'], title)
    playing = session_state == 'PLAYING'
    recorded_state = None
    if raw.get('recorded'):
        recorded_state, earlier_match, earlier_titles = session_evidence(raw.get('recording_session', []), title)
        playing = playing and recorded_state == 'PLAYING'
        if earlier_match is False or (title is None and earlier_titles != titles):
            matches = False
    return {'taps': rows, 'network': raw['network'], 'extras': sorted(events), 'errors': len(errors),
            'action_count': len(points) if 'actions' in raw else None,
            'session_matches': matches, 'playing': playing, 'session_state': session_state,
            'recorded_state': recorded_state, 'refreshes': refreshes, 'response_codes': '|'.join(response_codes),
            'structured_events': scenario_structured_events}


SCENARIOS = {**cases(), **controls(), **queue_cases(), **supplemental_cases(), **constrained_cases()}
SCENARIO_COUNTS = {name: sum(isinstance(a, tuple) for a in actions)
                   for name, (_, actions, _) in SCENARIOS.items()}


def is_final_selection_advancing(data):
    final = data['taps'][-1]
    return (final['result'] in ('PASS', 'SLOW') and final['advanced'] and data['playing']
            and data['session_matches'] is not False)


def resume_matches(name, rows):
    if not name.endswith('resume') and name not in {'history', 'history-center'}:
        return None
    if len(rows) != 2 or not rows[0].get('video') or rows[0]['video'] != rows[1].get('video'):
        return False
    target, actual = int(rows[-1].get('start') or 0), int(rows[-1].get('from_ms') or 0)
    return target > 5000 and actual >= 5000 and abs(target - actual) <= 2000


def verify(name, data):
    rows = data['taps']
    if not rows or len(rows) != SCENARIO_COUNTS.get(name, len(rows)) or data.get('action_count') not in (None, len(rows)):
        return False
    videos = [r.get('video') for r in rows]
    if data['extras'] or data['errors'] or not is_final_selection_advancing(data):
        return False
    if any(r['result'] != 'PASS' for r in rows):
        return False
    alternating = name.startswith(('aba-', 'queue-aba-', 'mobile-aba-')) or name in {
        'burst', 'mobile-burst', 'slow-burst', 'search-aba'}
    if alternating and (len(set(videos)) != 2 or any(v != videos[i % 2] for i, v in enumerate(videos))):
        return False
    resume = resume_matches(name, rows)
    if resume is False:
        return False
    if len(rows) == 2:
        repeat = name.startswith('retap-') or resume is True
        if repeat != (videos[0] == videos[1]):
            return False
    before, after = data['network']
    if name.startswith(('switch-', 'during-')):
        source, target = ('WIFI', 'MOBILE') if 'WIFI' in name else ('MOBILE', 'WIFI')
        return before.startswith(source) and after.startswith(target)
    if name in SCENARIOS and not before.startswith(SCENARIOS[name][0]):
        return False
    return before == after and before != 'unknown'


def report(output):
    fields = ['name', 'step', 'network', 'case_ok', 'playing', 'session_matches', 'errors', 'extras',
              'result', 'surface', 'expected', 'video', 'input_begin_ms', 'input_end_ms',
              'tap', 'generation', 'attributed_generation', 'us',
              'ttff', 'playing_ms', 'decoded', 'hit', 'provider', 'start',
              'advanced', 'continuous_progress', 'discontinuities', 'from_ms', 'to_ms',
              'replay', 'replay_from_ms', 'retries', 'recovered403',
              'source_attempt_id', 'source_attempts', 'load_failures',
              'attempt_http_codes', 'http_attribution',
              'recovery_attempts', 'recovery_confirmed', 'cancelled',
              'terminal_error', 'failure_stage',
              'attempt_client', 'attempt_presentation', 'attempt_lifecycle',
              'tap_to_build_us', 'build_us', 'queue_us', 'raster_us',
              'recorded', 'session_state', 'scenario_refreshes', 'scenario_response_codes',
              'resume_ok', 'recorded_state', 'next_tap']
    plan_file = output / 'plan.json'
    planned = json.loads(plan_file.read_text()) if plan_file.exists() else None
    results = Counter()
    completed = set()
    invalid = []
    successful = progressing = 0
    with (output / 'taps.csv').open('w', newline='') as stream:
        writer = csv.DictWriter(stream, fieldnames=fields, lineterminator='\n')
        writer.writeheader()
        for path in sorted(output.glob('*/trial.json')):
            name = path.parent.name
            raw = json.loads(path.read_text())
            scenario = name.split('-', 1)[1]
            count = len(raw['windows'])
            if (not count or (planned is not None and planned.get(name) != count)
                    or SCENARIO_COUNTS.get(scenario, count) != count
                    or ('actions' in raw and sum(isinstance(a, list) for a in raw['actions']) != count)):
                invalid.append(name)
                continue
            data = score(raw, path.with_name('events.log').read_text().splitlines())
            ok = verify(scenario, data)
            completed.add(name)
            successful += ok
            progressing += is_final_selection_advancing(data)
            for step, row in enumerate(data['taps'], 1):
                results[row['result']] += 1
                left, right = raw['windows'][step - 1]
                writer.writerow({**row, 'name': name, 'step': step, 'case_ok': ok,
                                 'input_begin_ms': left, 'input_end_ms': right,
                                 'network': '->'.join(data['network']), 'playing': data['playing'],
                                 'session_matches': data['session_matches'], 'session_state': data['session_state'],
                                 'scenario_refreshes': data['refreshes'],
                                 'scenario_response_codes': data['response_codes'],
                                 'recorded': raw.get('recorded', path.with_name('screen.mp4').exists()),
                                 'recorded_state': data['recorded_state'],
                                 'resume_ok': resume_matches(scenario, data['taps']),
                                 'errors': data['errors'], 'extras': len(data['extras'])})
    interrupted = sorted(p.parent.name for p in output.glob('*/incomplete.json'))
    missing = sorted(set(planned) - completed) if planned is not None else None
    summary = {
        'completed_cases': len(completed), 'successful_cases': successful,
        'advancing_final': progressing, 'intended_in_completed': sum(results.values()), 'results': results,
        'planned_cases': len(planned) if planned is not None else None,
        'planned_selections': sum(planned.values()) if planned is not None else None,
        'interrupted_cases': interrupted, 'unscored_cases': missing, 'invalid_counts': invalid,
    }
    (output / 'summary.json').write_text(json.dumps(summary, indent=2) + '\n')
    return summary


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('output', type=Path)
    parser.add_argument('--cases', default='.*', help='regular expression, full match')
    parser.add_argument('--repeat', type=int, default=1)
    parser.add_argument('--record-final', action='store_true',
                        help='supplemental 7s MP4 during the final actions; use --cases for short bursts only')
    suite = parser.add_mutually_exclusive_group()
    suite.add_argument('--controls', action='store_true', help='separate held-touch and navigation controls')
    suite.add_argument('--queue', action='store_true', help='queue, transport buttons and miniplayer')
    suite.add_argument('--supplemental', action='store_true', help='uploads, isolated cold rows and mobile bursts')
    suite.add_argument('--constrained', action='store_true', help='longer setup waits on a separately shaped link')
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument('--clear-disposable-avd', action='store_true',
                      help='allow clearing KTuber data for EVERY case on emulator-5562')
    mode.add_argument('--report-only', action='store_true', help='rebuild taps.csv from existing logs')
    args = parser.parse_args()
    if args.report_only:
        if args.record_final:
            parser.error('--record-final requires a new device run')
        try:
            summary = report(args.output)
            print(json.dumps(summary))
            checked_profile(args.output)
        except (OSError, ValueError, TypeError, KeyError, IndexError) as error:
            parser.error(str(error))
        if (not summary['completed_cases'] or summary['interrupted_cases']
                or summary['unscored_cases'] or summary['invalid_counts']):
            raise SystemExit(2)
        return
    if args.queue:
        matrix = queue_cases()
    elif args.controls:
        matrix = controls()
    elif args.supplemental:
        matrix = supplemental_cases()
    elif args.constrained:
        matrix = constrained_cases()
    else:
        matrix = cases()
    chosen = {k: v for k, v in matrix.items() if re.fullmatch(args.cases, k)}
    if not chosen or args.repeat < 1:
        parser.error('empty matrix')
    if args.record_final:
        for name, (_, actions, _) in chosen.items():
            try:
                recording_plan(actions)
            except ValueError as error:
                parser.error(f'{name}: {error}')
    if (shell('getprop ro.kernel.qemu') != '1' or shell('wm size') != 'Physical size: 1080x2400'
            or shell('wm density') != 'Physical density: 420' or network() != 'WIFI'):
        parser.error('requires disposable emulator-5562, 1080x2400 @ 420 dpi, Wi-Fi')
    args.output.mkdir(parents=True)
    apk = shell(f'pm path {PKG} | cut -d: -f2 | xargs sha256sum')
    if not re.search(r'^[0-9a-f]{64}\s+/.*?/base\.apk$', apk, re.MULTILINE):
        parser.error('cannot verify installed KTuber base.apk')
    profile = emulator_network()
    (args.output / 'network.json').write_text(json.dumps(profile, indent=2) + '\n')
    (args.output / 'apk.txt').write_text(apk + '\n')
    plan = {f'{i+1}-{name}': sum(isinstance(a, tuple) for a in spec[1])
            for i in range(args.repeat) for name, spec in chosen.items()}
    (args.output / 'plan.json').write_text(json.dumps(plan, indent=2) + '\n')
    failed = False
    try:
        for i in range(args.repeat):
            for name, spec in chosen.items():
                folder = args.output / f'{i+1}-{name}'
                folder.mkdir()
                try:
                    data = trial(folder, spec, record=args.record_final)
                except (subprocess.SubprocessError, OSError, RuntimeError) as error:
                    (folder / 'incomplete.json').write_text(json.dumps({
                        'network': spec[0], 'actions': spec[1], 'error': str(error),
                    }, indent=2))
                    raise
                (folder / 'score.json').write_text(json.dumps(data, indent=2))
                rows = data['taps']
                ok = verify(name, data)
                failed |= not ok
                print(folder.name, *[f"{r['result']}:{r.get('us', -1)}" for r in rows],
                      'progress' if rows[-1].get('advanced') else 'NO_PROGRESS', flush=True)
    finally:
        try:
            summary = report(args.output)
            print(json.dumps(summary), flush=True)
        finally:
            connect('WIFI')
    final_apk = shell(f'pm path {PKG} | cut -d: -f2 | xargs sha256sum')
    final_profile = emulator_network()
    (args.output / 'apk-end.txt').write_text(final_apk + '\n')
    (args.output / 'network-end.json').write_text(json.dumps(final_profile, indent=2) + '\n')
    if final_apk != apk or final_profile != profile:
        parser.error('APK or network shaping changed during the run')
    if summary['interrupted_cases'] or summary['unscored_cases'] or summary['invalid_counts']:
        raise SystemExit(2)
    raise SystemExit(1 if failed else 0)


if __name__ == '__main__':
    main()
