import json
import struct
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from watch_frames import MARKER, timestamps
from watch_matrix import audit_matrix, audit_suite
from watch_stress import (
    MINI_NEXT,
    PKG,
    PLAYLIST,
    PLAYLIST_IDS,
    SESSION_TITLES,
    P,
    Q,
    cases,
    checked_profile,
    controls,
    emulator_network,
    launched_pids,
    media_session,
    queue_cases,
    record_tail,
    recording_plan,
    report,
    resume_matches,
    score,
    supplemental_cases,
    verify,
)


def sample(video, tap, us=100000, generation=1):
    tag = f'videoId={video} tapMs={tap}'
    frame = {'T1_Tap': tap, 'hasTouch': True, 'slot': 'main', 'videoId': video, 'ttffMs': 5}
    return [
        f'KTUBER_WATCH_TAP: {tag} matched=true',
        f'KTUBER_WATCH_START: {tag} startMs=0',
        'KTUBER_TTFF: ' + json.dumps(frame),
        f'KTUBER_PLAYING: {tag} tapToPlayingMs=10',
        f'KTUBER_ADVANCING: {tag} fromMs=0 toMs=300',
        f'KTUBER_WATCH_RASTER: phase=playing {tag} generation={generation} tapToRasterUs={us}',
    ]


def run(stamps, logs):
    raw = {
        'windows': [(stamp - 20, stamp + 10) for stamp in stamps],
        'network': ['WIFI', 'WIFI'],
        'session': ['state=PLAYING(3)'],
    }
    return score(raw, logs)


class WatchStressTest(unittest.TestCase):
    def test_threshold_in_microseconds_and_last_item_must_advance(self):
        events = sample('A', 1000, us=200000)
        self.assertTrue(verify('first', run([1000], events)))
        self.assertFalse(verify('first', run([1000], sample('A', 1000, us=200001))))
        self.assertFalse(verify('first', run([1000], events[:4] + events[5:])))
        self.assertFalse(verify('first', run([1000], events + events)))

    def test_no_success_for_poster_native_only_injected_or_missing_selections(self):
        events = sample('A', 1000)
        poster = events[-1].replace('phase=playing', 'phase=posterFree')
        self.assertFalse(verify('first', run([1000], events[:-1] + [poster])))
        self.assertFalse(verify('first', run([1000], events[:-1])))
        for key, value in [('hasTouch', False), ('slot', 'shorts')]:
            info = json.loads(events[2].split(': ', 1)[1])
            events[2] = 'KTUBER_TTFF: ' + json.dumps({**info, key: value})
            self.assertFalse(verify('first', run([1000], events)))
        self.assertEqual(run([1000], [])['taps'][0]['result'], 'NO_SELECTION')

    def test_a_b_a_matches_delayed_same_id_by_release_not_log_order(self):
        a1 = sample('A', 1000)
        b = sample('B', 1200, generation=2)
        a2 = sample('A', 1400, generation=3)
        data = run([1000, 1200, 1400], a1[:-1] + b[:-1] + a2 + [b[-1], a1[-1]])
        self.assertTrue(verify('aba-50', data))
        self.assertEqual([r['generation'] for r in data['taps']], ['1', '2', '3'])
        wrong = run([1000, 1200, 1400], a1 + b + sample('B', 1400, generation=3))
        self.assertFalse(verify('aba-50', wrong))
        a2[4] = a2[4].replace('videoId=A', 'videoId=B')
        self.assertEqual(run([1400], a2)['taps'][0]['result'], 'MISMATCH')

    def test_adjacent_windows_use_order_and_do_not_steal_a_missing_release(self):
        raw = {'windows': [(980, 1000), (1000, 1020)], 'network': ['WIFI', 'WIFI'], 'session': []}
        a, b = sample('A', 1001), sample('B', 1009, generation=2)
        data = score(raw, b + a)
        self.assertEqual([r['tap'] for r in data['taps']], [1001, 1009])
        self.assertEqual([r['result'] for r in data['taps']], ['AFTER_NEXT_TAP', 'PASS'])
        self.assertEqual([r['result'] for r in score(raw, b)['taps']], ['AMBIGUOUS', 'AMBIGUOUS'])

    def test_one_unrelated_missing_step_does_not_obscure_forced_pairs(self):
        raw = {'windows': [(900, 910), (1020, 1040), (1040, 1050)], 'network': ['WIFI'] * 2, 'session': []}
        data = score(raw, sample('A', 1032) + sample('B', 1045, generation=2))
        self.assertEqual([r.get('tap') for r in data['taps']], [None, 1032, 1045])
        self.assertEqual([r['result'] for r in data['taps']], ['NO_SELECTION', 'AFTER_NEXT_TAP', 'PASS'])

    def test_ambiguous_but_real_release_still_supersedes_earlier_raster(self):
        raw = {'windows': [(900, 910), (1020, 1040), (1040, 1050)], 'network': ['WIFI'] * 2, 'session': []}
        data = score(raw, sample('A', 905, us=143000) + sample('B', 1045, generation=2))
        self.assertEqual([r['result'] for r in data['taps']], ['AFTER_NEXT_TAP', 'AMBIGUOUS', 'AMBIGUOUS'])
        self.assertEqual(data['taps'][0]['next_tap'], 1045)
        self.assertEqual(data['extras'], [1045])

    def test_only_a_playing_raster_miss_invalidates_the_playing_frame(self):
        miss = 'KTUBER_WATCH_RASTER_MISS: videoId=A generation=1 tapMs=1000 posterFree=true playing=false'
        self.assertTrue(verify('first', run([1000], sample('A', 1000) + [miss])))
        self.assertFalse(verify('first', run([1000], sample('A', 1000) + [miss.replace('false', 'true')])))

    def test_recorded_run_needs_both_session_snapshots_to_match(self):
        vid = PLAYLIST_IDS[P]
        session = ['state=PLAYING(3)', 'description=' + SESSION_TITLES[vid]]
        raw = {'windows': [(990, 1010)], 'network': ['WIFI'] * 2, 'session': session, 'recorded': True}
        for before in ([], ['state=ERROR(7)', session[1]], [session[0], 'description=Wrong title']):
            self.assertFalse(verify('first', score({**raw, 'recording_session': before}, sample(vid, 1000))))
        self.assertTrue(verify('first', score({**raw, 'recording_session': session}, sample(vid, 1000))))

    def test_truncated_alternation_or_queue_never_passes(self):
        data = run([1000, 1200], sample('A', 1000) + sample('B', 1200, generation=2))
        for name in ('aba-50', 'queue-aba-0', 'queue-100', 'search-aba'):
            self.assertFalse(verify(name, data))
        self.assertFalse(verify('queue-repeat', run([1000], sample('A', 1000))))
        self.assertFalse(verify('mini-next', run([1000], sample('A', 1000))))
        self.assertTrue(verify('back-0', data))
        data['action_count'] = 3
        self.assertFalse(verify('back-0', data))

    def test_queue_return_requires_a_new_final_a_and_progress(self):
        a1, b, a2 = sample('A', 1000), sample('B', 1200, generation=2), sample('A', 1400, generation=3)
        def check(last):
            return verify('queue-aba-0', run([1000, 1200, 1400], a1 + b + last))
        self.assertTrue(check(a2))
        self.assertFalse(check(a2[:4] + a2[5:]))
        self.assertFalse(check(sample('B', 1400, generation=3)))

    def test_switched_before_frame_does_not_count_as_pass(self):
        a, b = sample('A', 1000), sample('B', 1060, generation=2)
        for logs, status in [(a, 'AFTER_NEXT_TAP'), (a[:2], 'REPLACED_BEFORE_FRAME')]:
            data = run([1000, 1060], logs + b)
            self.assertEqual([r['result'] for r in data['taps']], [status, 'PASS'])
            self.assertFalse(verify('back-0', data))

    def test_replay_requires_new_generation_and_only_a_rewound_standby_can_be_predecoded(self):
        events = sample('A', 1000)
        events[2] = events[2][:-1] + ', "preDecodedHit": false}'
        replay = 'KTUBER_WATCH_REPLAY: videoId=A tapMs=1000 generation=1 inPlace=false fromMs=419'
        row = run([1000], events + [replay])['taps'][0]
        self.assertEqual((row['result'], row['replay'], row['replay_from_ms']), ('PASS', 'returned', '419'))
        for bad in (replay.replace('generation=1', 'generation=2'), replay.replace('fromMs=419', 'fromMs=0')):
            self.assertEqual(run([1000], events + [bad])['taps'][0]['result'], 'MISMATCH')
        events[2] = events[2].replace('false', 'true')
        self.assertEqual(run([1000], events + [replay])['taps'][0]['result'], 'MISMATCH')
        rewound = replay + ' rewound=true'
        self.assertTrue(verify('first', run([1000], events + [rewound])))
        self.assertFalse(verify('first', run([1000], events + [rewound.replace('false', 'true')])))

    def test_accepted_but_not_dispatched_is_distinct_from_no_frame(self):
        a = sample('A', 1000)
        b = sample('B', 1050, generation=2)
        self.assertEqual(run([1000], a[:1])['taps'][0]['result'], 'NOT_DISPATCHED')
        self.assertEqual(run([1000], a[:2])['taps'][0]['result'], 'NO_FRAME')
        rows = run([1000, 1050], a[:1] + b)['taps']
        self.assertEqual([r['result'] for r in rows], ['REPLACED_BEFORE_START', 'PASS'])

    def test_reference_playlist_rejects_wrong_final_video_even_if_it_plays(self):
        raw = {'windows': [(990, 1010), (1290, 1310)], 'actions': [PLAYLIST, P, (*Q, 70)],
               'network': ['WIFI', 'WIFI'], 'session': ['state=PLAYING(3)',
                                                        'description=' + SESSION_TITLES[PLAYLIST_IDS[Q]] + ', Dua Lipa, null']}
        first = sample(PLAYLIST_IDS[P], 1000)
        wrong = score(raw, first + sample('C', 1300, generation=2))
        self.assertEqual(wrong['taps'][1]['result'], 'WRONG_SELECTION')
        self.assertFalse(verify('held-0', wrong))
        correct = score(raw, first + sample(PLAYLIST_IDS[Q], 1300, generation=2))
        self.assertTrue(verify('held-0', correct))
        raw['session'][1] = 'description=' + SESSION_TITLES[PLAYLIST_IDS[P]]
        reverted = score(raw, first + sample(PLAYLIST_IDS[Q], 1300, generation=2))
        self.assertTrue(reverted['taps'][-1]['advanced'])
        self.assertFalse(reverted['session_matches'])
        self.assertFalse(verify('held-0', reverted))

    def test_old_process_is_ignored_but_same_trial_extra_selection_or_crash_fails(self):
        raw = {'windows': [(990, 1010)], 'since': 0.8,
               'network': ['WIFI', 'WIFI'], 'session': ['state=PLAYING(3)']}
        logs = ['  0.049 111 I ' + line for line in sample('old', 42)]
        logs += ['  0.050 111 E flutter : old error'] + sample('A', 1000)
        self.assertTrue(verify('first', score(raw, logs)))
        self.assertFalse(verify('first', score(raw, logs + sample('extra', 920))))
        self.assertFalse(verify('first', score(raw, logs + ['  1.5 111 F libc : Fatal signal 6'])))

    def test_stale_generation_short_progress_or_wrong_network_fails(self):
        stale = run([1000, 1300], sample('A', 1000) + sample('B', 1300))
        self.assertEqual(stale['taps'][1]['result'], 'MISMATCH')
        lines = sample('A', 1000)
        lines[4] = lines[4].replace('toMs=300', 'toMs=249')
        self.assertFalse(verify('first', run([1000], lines)))
        data = run([1000], sample('A', 1000))
        data['network'] = ['MOBILE[LTE]', 'MOBILE[NR]']
        self.assertFalse(verify('switch-MOBILE-0', data))
        data['network'][1] = 'WIFI'
        self.assertTrue(verify('switch-MOBILE-0', data))
        self.assertFalse(verify('switch-WIFI-0', data))

    def test_fast_resume_cannot_pass_with_stale_position_or_wrong_network(self):
        current = sample('A', 1400, generation=2)
        current[1] = current[1].replace('startMs=0', 'startMs=9101')
        for position, expected in [(3200, False), (7100, False), (7101, True), (9101, True), (12000, False)]:
            current[4] = f'KTUBER_ADVANCING: videoId=A tapMs=1400 fromMs={position} toMs={position + 300}'
            data = run([1000, 1400], sample('A', 1000) + current)
            self.assertEqual(verify('wifi-resume', data), expected)
            self.assertFalse(verify('lte-resume', data))
            data['network'] = ['MOBILE[LTE]', 'MOBILE[LTE]']
            self.assertEqual(verify('lte-resume', data), expected)

    def test_process_that_crashed_is_found_even_if_pidof_only_sees_the_restart(self):
        log = f'''  1.500 10 20 I am_proc_start: [0,111,123,{PKG},activity]
          4.201 10 20 I am_proc_start: [0,222,123,{PKG},activity]
          4.301 10 20 I am_proc_start: [0,333,123,{PKG}:other,service]
          5.003 10 20 I am_proc_start: [0,444,123,{PKG},service]'''
        self.assertEqual(launched_pids(log, 4.2), ['222', '444'])

    def test_playing_other_package_does_not_hide_stopped_session(self):
        dump = f'''package={PKG}
          state=PlaybackState {{state=ERROR(7)}}
          metadata: size=1, description=KTuber
        package=another.app
          state=PlaybackState {{state=PLAYING(3)}}'''
        self.assertEqual(media_session(dump), ['state=PlaybackState {state=ERROR(7)}',
                                               'metadata: size=1, description=KTuber'])

    def test_unrelated_session_or_substring_title_cannot_certify_playback(self):
        title = SESSION_TITLES[PLAYLIST_IDS[Q]]
        dump = f'''package={PKG}
          state=PlaybackState {{state=PLAYING(3)}}
        package={PKG}
          metadata: size=1, description={title}'''
        raw = {'windows': [(990, 1010)], 'network': ['WIFI', 'WIFI'], 'session': media_session(dump)}
        logs = sample(PLAYLIST_IDS[Q], 1000)
        self.assertFalse(verify('first', score(raw, logs)))
        for other in (f'Fake {title}', f'{title} cover', 'Houdini'):
            raw['session'] = ['state=PLAYING(3)', 'description=' + other]
            self.assertFalse(verify('first', score(raw, logs)))
        raw['session'] = ['state=PLAYING(3)', 'state=PAUSED(2)', 'description=' + title]
        self.assertFalse(verify('first', score(raw, logs)))

    def test_mini_raster_cannot_replace_a_missing_watch_frame_or_vice_versa(self):
        raw = {'windows': [(990, 1010)], 'network': ['WIFI', 'WIFI'], 'session': ['state=PLAYING(3)']}
        raw['session'].append('description=' + SESSION_TITLES[PLAYLIST_IDS[Q]])
        watch = sample(PLAYLIST_IDS[Q], 1000, generation=2)
        mini = [line.replace('WATCH_RASTER', 'MINI_RASTER') for line in watch]
        self.assertFalse(verify('first', score(raw, mini)))
        raw['actions'] = [PLAYLIST, P, MINI_NEXT]
        raw['windows'].insert(0, (690, 710))
        first = sample(PLAYLIST_IDS[P], 700)
        self.assertFalse(verify('mini-next', score(raw, first + watch)))
        self.assertTrue(verify('mini-next', score(raw, first + mini)))
        data = score(raw, first + mini + [watch[-1].replace('100000', '350000')])
        self.assertEqual(data['taps'][1]['surface'], 'MINI')
        self.assertEqual(data['taps'][1]['us'], 100000)

    def test_interrupted_run_keeps_completed_misses_and_unscored_cases_separate(self):
        with tempfile.TemporaryDirectory() as tmp:
            output = Path(tmp)
            (output / 'plan.json').write_text(json.dumps({'1-a': 1, '1-b': 2, '1-c': 1}))
            a = output / '1-a'
            a.mkdir()
            (a / 'trial.json').write_text(json.dumps({
                'windows': [[900, 930]], 'network': ['WIFI', 'WIFI'], 'session': [],
            }))
            (a / 'events.log').write_text('')
            b = output / '1-b'
            b.mkdir()
            (b / 'incomplete.json').write_text('{}')
            summary = report(output)
            self.assertEqual(summary['planned_selections'], 4)
            self.assertEqual(summary['intended_in_completed'], 1)
            self.assertEqual(summary['results'], {'NO_SELECTION': 1})
            self.assertEqual(summary['interrupted_cases'], ['1-b'])
            self.assertEqual(summary['unscored_cases'], ['1-b', '1-c'])
            self.assertEqual(json.loads((output / 'summary.json').read_text()), summary)

    def test_report_never_certifies_a_plan_with_missing_windows(self):
        with tempfile.TemporaryDirectory() as tmp:
            output = Path(tmp)
            (output / 'plan.json').write_text(json.dumps({'1-probe': 3}))
            folder = output / '1-probe'
            folder.mkdir()
            (folder / 'trial.json').write_text(json.dumps({
                'windows': [[990, 1010]], 'network': ['WIFI', 'WIFI'], 'session': ['state=PLAYING(3)'],
            }))
            (folder / 'events.log').write_text('\n'.join(sample('A', 1000)))
            summary = report(output)
            self.assertEqual(summary['completed_cases'], 0)
            self.assertEqual(summary['successful_cases'], 0)
            self.assertEqual(summary['invalid_counts'], ['1-probe'])
            self.assertEqual(summary['unscored_cases'], ['1-probe'])

    def test_refresh_log_without_recovered_playback_is_still_a_failed_resume(self):
        logs = sample('A', 1000) + sample('A', 11000, generation=2)[:2]
        logs[-1] = logs[-1].replace('startMs=0', 'startMs=9047')
        logs.extend([
            '  11.500 W KtuberMedia3Engine: HTTP 403/410 on slot=main videoId=A at 9047ms; refreshing manifest once',
            '  11.701 I KtuberMedia3Engine: Recovered HTTP 403/410 on slot=main videoId=A at 9047ms',
            '  12.000 E KtuberMedia3Engine: Caused by: G.D: Response code: 403',
        ])
        raw = {'windows': [(995, 1010), (10990, 11010)], 'network': ['MOBILE[NR]'] * 2,
               'session': ['state=PlaybackState {state=ERROR(7)}']}
        data = score(raw, logs)
        self.assertEqual((data['session_state'], data['response_codes'], data['refreshes']), ('ERROR', '403', 1))
        self.assertEqual(data['taps'][-1]['result'], 'NO_FRAME')
        self.assertIsNone(data['taps'][-1]['recovered403'])
        self.assertFalse(resume_matches('lte-resume', data['taps']))
        self.assertFalse(verify('lte-resume', data))

    def test_resume_position_is_independent_of_timing_and_cannot_change_id(self):
        rows = [{'video': 'A'}, {'video': 'A', 'result': 'SLOW', 'start': '9200', 'from_ms': '9201'}]
        self.assertTrue(resume_matches('playlist-resume', rows))
        self.assertTrue(resume_matches('history-center', rows))
        self.assertFalse(resume_matches('history', [rows[0], {'result': 'NO_SELECTION'}]))
        rows[-1]['video'] = 'B'
        self.assertFalse(resume_matches('playlist-resume', rows))
        self.assertIsNone(resume_matches('queue-0', rows))

    def test_recording_preserves_input_windows_and_removes_only_its_temporary_mp4(self):
        _, actions, _ = queue_cases()['queue-burst']
        with (patch('watch_stress.play', side_effect=[[(990, 1000)], [(1200, 1210)] * 6]) as play,
              patch('watch_stress.subprocess.Popen') as start, patch('watch_stress.adb') as adb,
              patch('watch_stress.shell') as shell, patch('watch_stress.time.sleep')):
            proc = start.return_value.__enter__.return_value
            proc.poll.side_effect = [None, 0]
            proc.wait.return_value = 0
            folder = Path('test')
            windows = record_tail(actions, folder)
            self.assertEqual(len(windows), 7)
            self.assertEqual(play.call_args_list[0].args[0] + play.call_args_list[1].args[0], actions)
            self.assertNotIn('snap', play.call_args_list[1].args[0])
            command = start.call_args.args[0]
            self.assertEqual(command[:5], ['adb', '-s', 'emulator-5562', 'shell', 'screenrecord'])
            self.assertRegex(command[-1], r'^/sdcard/ktuber-[a-f0-9]{32}\.mp4$')
            adb.assert_called_once_with('pull', command[-1], 'test/screen.mp4')
            shell.assert_called_once_with('rm -f ' + command[-1])

    def test_early_recording_preserves_setup_wait_and_keeps_fling_and_tap_together(self):
        for name in ['wifi-first-2300', 'lte-first-3300', 'wifi-scroll', 'search-early',
                     'search-scroll', 'scroll-many', 'background', 'pip-return']:
            actions = cases()[name][1]
            setup, lead, tail = recording_plan(actions)
            self.assertEqual((*setup[:-1], setup[-1] + lead, *tail), actions)
            self.assertNotIn('snap', setup)
            self.assertFalse(any(isinstance(a, tuple) for a in setup))
        for actions in [(), (P, Q), ('snap', P, 5000, Q), ('snap', P, 'input keyevent 4')]:
            with self.assertRaises(ValueError):
                recording_plan(actions)

    def test_winscope_uses_actual_irregular_pts_and_rejects_bad_recordings(self):
        header = b'mp4' + MARKER + struct.pack('<IqI', 2, 500, 3)
        good = header + struct.pack('<3q', 1_000_000_000, 1_009_250_000, 1_222_000_000)
        self.assertEqual(timestamps(good), [1000., 1009.25, 1222.])
        for bad in (b'', MARKER, good[:-1], MARKER + struct.pack('<IqI', 1, 500, 0),
                    header + struct.pack('<3q', 1, 100, 50)):
            with self.assertRaises(ValueError):
                timestamps(bad)

    def test_network_profile_records_emulator_shaping_not_the_radio_name(self):
        status = '''Current network status:
  download speed: 14400000 bits/s (1800.0 KB/s)
  upload speed:  5760000 bits/s (720.0 KB/s)
  minimum latency: 60 ms
  maximum latency: 100 ms
OK'''
        with patch('watch_stress.adb', return_value=status) as adb:
            self.assertEqual(emulator_network(), {
                'download_speed_bps': 14400000, 'upload_speed_bps': 5760000,
                'minimum_latency_ms': 60, 'maximum_latency_ms': 100,
            })
            adb.assert_called_once_with('emu', 'network', 'status')
        with patch('watch_stress.adb', return_value='MOBILE[NR]'), self.assertRaises(RuntimeError):
            emulator_network()

    def test_rejects_incomplete_or_changed_end_of_suite_evidence(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            self.assertIsNone(checked_profile(root))
            (root / 'apk.txt').write_text('a' * 64 + '  /app/base.apk\n')
            (root / 'network.json').write_text('{"minimum_latency_ms": 60}')
            with self.assertRaisesRegex(ValueError, 'missing'):
                checked_profile(root)
            (root / 'apk-end.txt').write_text((root / 'apk.txt').read_text())
            (root / 'network-end.json').write_text('{"minimum_latency_ms": 60}')
            self.assertEqual(checked_profile(root), {'minimum_latency_ms': 60})
            (root / 'network-end.json').write_text('{"minimum_latency_ms": 0}')
            with self.assertRaisesRegex(ValueError, 'changed'):
                checked_profile(root)
            (root / 'network-end.json').write_text((root / 'network.json').read_text())
            (root / 'apk-end.txt').write_text('b' * 64 + '  /app/base.apk\n')
            with self.assertRaisesRegex(ValueError, 'changed'):
                checked_profile(root)

    def test_offline_matrix_rejects_changed_actions_recordings_and_mixed_apks(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            folder = root / '1-test'
            folder.mkdir()
            (root / 'apk.txt').write_text('a' * 64 + '  /app/base.apk\n')
            (root / 'plan.json').write_text('{"1-test": 1}')
            raw = {'windows': [[990, 1010]], 'actions': [1000, list(P)], 'network': ['WIFI'] * 2,
                   'session': ['state=PLAYING(3)']}
            (folder / 'trial.json').write_text(json.dumps(raw))
            (folder / 'events.log').write_text('\n'.join(sample('A', 1000)))
            matrix = {'test': ('WIFI', (1000, P), 4000)}
            original = audit_suite(root, matrix)
            self.assertEqual(original[1]['successful_cases'], 1)
            self.assertEqual(original[1]['successful_with_title'], 0)
            self.assertEqual(original[1]['measured'], 1)
            self.assertEqual(original[1]['timely_with_progress'], 1)
            with (patch('watch_matrix.audit_suite', return_value=original),
                  patch('watch_matrix.checked_profile', side_effect=[None, {'minimum_latency_ms': 0}]),
                  self.assertRaisesRegex(ValueError, 'unverified network shaping')):
                audit_matrix(root, root, root)
            with self.assertRaises(ValueError):
                audit_suite(root, {'test': ('WIFI', (1000, Q), 4000)})
            (folder / 'screen.mp4').touch()
            with self.assertRaises(ValueError):
                audit_suite(root, matrix)
            with (patch('watch_matrix.audit_suite', side_effect=[original, ('b' * 64, *original[1:])]),
                  self.assertRaisesRegex(ValueError, 'different installed APK')):
                audit_matrix(root, root, root)

    def test_supplemental_controls_are_distinct_from_the_107_trial_matrix(self):
        extra = supplemental_cases()
        self.assertFalse(extra.keys() & (cases().keys() | controls().keys() | queue_cases().keys()))
        self.assertEqual(extra['mobile-burst'][1], cases()['burst'][1])
        self.assertEqual(extra['mobile-aba-50'][0], 'MOBILE')
        for network in ('wifi', 'mobile'):
            for rank in (3, 4):
                actions = extra[f'{network}-single-{rank}'][1]
                self.assertEqual(sum(isinstance(a, tuple) for a in actions), 1)
                self.assertEqual(actions[-1], list(PLAYLIST_IDS)[rank - 1])

    def test_all_cases_have_a_final_target(self):
        for matrix in [cases(), controls(), queue_cases(), supplemental_cases()]:
            for name, (_, actions, _) in matrix.items():
                self.assertTrue(any(isinstance(action, tuple) for action in actions), name)

    def test_two_taps_only_second_receives_http_error_attribution_isolated(self):
        first = sample('A', 1000, generation=1)
        second = sample('B', 2000, generation=2)[:2]
        structured = [
            'KTUBER_SOURCE_ATTEMPT: ' + json.dumps({
                'slot': 'main', 'videoId': 'A', 'playGeneration': 1, 'sourceAttemptId': 1,
                'clientUsed': 'ANDROID', 'presentationType': 'VOD_IN_MEMORY_DASH',
                'resolvedLifecycle': 'VOD',
            }),
            'KTUBER_SOURCE_ATTEMPT: ' + json.dumps({
                'slot': 'main', 'videoId': 'B', 'playGeneration': 2, 'sourceAttemptId': 1,
                'clientUsed': 'ANDROID', 'presentationType': 'LIVE_HLS',
                'resolvedLifecycle': 'LIVE_ACTIVE',
            }),
            'KTUBER_LOAD_FAILURE: ' + json.dumps({
                'slot': 'main', 'videoId': 'B', 'playGeneration': 2, 'sourceAttemptId': 1,
                'httpStatus': 403, 'resourceType': 'manifest', 'wasCanceled': True,
            }),
            'KTUBER_RECOVERY_ATTEMPT: ' + json.dumps({
                'slot': 'main', 'videoId': 'B', 'playGeneration': 2, 'sourceAttemptId': 1,
                'reason': 'HTTP_403_410', 'httpStatus': 403,
            }),
            'KTUBER_SOURCE_ATTEMPT: ' + json.dumps({
                'slot': 'main', 'videoId': 'B', 'playGeneration': 2, 'sourceAttemptId': 2,
                'clientUsed': 'IOS', 'presentationType': 'LIVE_DASH',
                'resolvedLifecycle': 'LIVE_ACTIVE',
            }),
            'KTUBER_TERMINAL_ERROR: ' + json.dumps({
                'slot': 'main', 'videoId': 'B', 'playGeneration': 2, 'sourceAttemptId': 2,
                'httpStatus': 403, 'failureStage': 'load',
                'errorCode': 'ERROR_CODE_IO_BAD_HTTP_STATUS',
            }),
        ]
        raw = {
            'windows': [(990, 1010), (1990, 2010)],
            'network': ['WIFI', 'WIFI'],
            'session': ['state=PlaybackState {state=ERROR(7)}'],
        }
        data = score(raw, first + second + structured)
        tap1, tap2 = data['taps']
        self.assertEqual(tap1['result'], 'PASS')
        self.assertEqual(tap1['attempt_http_codes'], '')
        self.assertEqual(tap1['load_failures'], 0)
        self.assertEqual(tap1['recovery_attempts'], 0)
        self.assertIsNone(tap1['terminal_error'])
        self.assertEqual(tap1['http_attribution'], 'generation')
        self.assertEqual(tap1['attempt_client'], 'ANDROID')

        self.assertEqual(tap2['result'], 'NO_FRAME')
        self.assertEqual(tap2['attributed_generation'], 2)
        self.assertEqual(tap2['source_attempts'], 2)
        self.assertEqual(tap2['attempt_http_codes'], '403')
        self.assertEqual(tap2['load_failures'], 1)
        self.assertEqual(tap2['recovery_attempts'], 1)
        self.assertIs(tap2['recovery_confirmed'], False)
        self.assertEqual(tap2['terminal_error'], 'ERROR_CODE_IO_BAD_HTTP_STATUS')
        self.assertEqual(tap2['failure_stage'], 'load')
        self.assertEqual(tap2['attempt_client'], 'IOS')
        self.assertEqual(tap2['attempt_presentation'], 'LIVE_DASH')

        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            folder = root / '1-two-taps'
            folder.mkdir()
            (folder / 'trial.json').write_text(json.dumps(raw))
            (folder / 'events.log').write_text('\n'.join(first + second + structured))
            report(root)
            import csv
            with (root / 'taps.csv').open() as fh:
                csv_rows = list(csv.DictReader(fh))
            self.assertEqual(len(csv_rows), 2)
            self.assertEqual(csv_rows[0]['attempt_http_codes'], '')
            self.assertEqual(csv_rows[1]['attempt_http_codes'], '403')
            self.assertEqual(csv_rows[0]['scenario_response_codes'], '403|403')
            self.assertEqual(csv_rows[1]['scenario_response_codes'], '403|403')

    def test_seek_jump_does_not_count_as_steady_playback_progression(self):
        jumped = sample('A', 1000)
        jumped[4] = 'KTUBER_ADVANCING: videoId=A tapMs=1000 fromMs=1000 toMs=15000'
        data_jump = run([1000], jumped)
        self.assertFalse(data_jump['taps'][0]['continuous_progress'])
        self.assertFalse(data_jump['taps'][0]['advanced'])
        self.assertFalse(verify('first', data_jump))

        disc_overlap = sample('A', 1000)
        disc_overlap[4] = 'KTUBER_ADVANCING: videoId=A tapMs=1000 fromMs=1000 toMs=4000'
        disc_overlap.append(
            'KTUBER_DISCONTINUITY: videoId=A tapMs=1000 generation=1 fromMs=1000 toMs=4000 reason=jump'
        )
        data_overlap = run([1000], disc_overlap)
        self.assertFalse(data_overlap['taps'][0]['continuous_progress'])
        self.assertEqual(data_overlap['taps'][0]['discontinuities'], 1)
        self.assertFalse(verify('first', data_overlap))

        post_seek = sample('A', 1000)
        post_seek[4] = 'KTUBER_ADVANCING: videoId=A tapMs=1000 fromMs=15000 toMs=15300'
        post_seek.append(
            'KTUBER_DISCONTINUITY: videoId=A tapMs=1000 generation=1 fromMs=1000 toMs=15000 reason=jump'
        )
        data_post = run([1000], post_seek)
        self.assertTrue(data_post['taps'][0]['continuous_progress'])
        self.assertEqual(data_post['taps'][0]['discontinuities'], 1)
        self.assertTrue(verify('first', data_post))

    def test_cancellation_and_recovery_confirmed_are_attributed_per_generation(self):
        t1 = sample('A', 1000, generation=1)[:2]
        t2 = sample('B', 1500, generation=2)
        structured = [
            'KTUBER_PLAYBACK_CANCELLED: ' + json.dumps({
                'slot': 'main', 'videoId': 'A', 'playGeneration': 1,
                'sourceAttemptId': 1, 'stage': 'startup', 'reason': 'superseded',
            }),
            'KTUBER_LOAD_FAILURE: ' + json.dumps({
                'slot': 'main', 'videoId': 'B', 'playGeneration': 2,
                'sourceAttemptId': 1, 'httpStatus': 403, 'resourceType': 'video',
            }),
            'KTUBER_RECOVERY_ATTEMPT: ' + json.dumps({
                'slot': 'main', 'videoId': 'B', 'playGeneration': 2,
                'sourceAttemptId': 1, 'reason': 'HTTP_403_410', 'httpStatus': 403,
            }),
            'KTUBER_RECOVERY_CONFIRMED: ' + json.dumps({
                'slot': 'main', 'videoId': 'B', 'playGeneration': 2,
                'sourceAttemptId': 2, 'reason': 'HTTP_403_410', 'clientUsed': 'IOS',
                'presentationType': 'VOD_IN_MEMORY_DASH',
            }),
        ]
        data = run([1000, 1500], t1 + t2 + structured)
        row1, row2 = data['taps']
        self.assertTrue(row1['cancelled'])
        self.assertEqual(row1['load_failures'], 0)
        self.assertFalse(row2['cancelled'])
        self.assertEqual(row2['load_failures'], 1)
        self.assertEqual(row2['recovery_attempts'], 1)
        self.assertIs(row2['recovery_confirmed'], True)
        self.assertEqual(row2['attempt_http_codes'], '403')
