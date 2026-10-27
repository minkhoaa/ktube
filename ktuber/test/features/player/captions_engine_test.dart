import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/innertube/models/caption_track.dart';
import 'package:ktuber/features/player/presentation/widgets/caption_overlay.dart';
import 'package:ktuber/features/player/presentation/widgets/caption_selector_sheet.dart';

void main() {
  test('parses WebVTT and YouTube XML timed text', () {
    final vtt = CaptionLine.parse(
      'WEBVTT\n\n00:00:01.000 --> 00:00:03.500\nHello there\n',
    );
    expect(vtt.single.start, const Duration(seconds: 1));
    expect(vtt.single.duration, const Duration(milliseconds: 2500));
    expect(vtt.single.text, 'Hello there');
    final xml = CaptionLine.parse(
      '<transcript><text start="2.5" dur="1.25">Hi &amp; bye</text></transcript>',
    );
    expect(xml.single.start, const Duration(milliseconds: 2500));
    expect(xml.single.text, 'Hi & bye');
  });

  test('finds only the caption active at playback position', () {
    const overlay = CaptionOverlay(
      position: Duration(seconds: 2),
      lines: [
        CaptionLine(
          start: Duration(seconds: 1),
          duration: Duration(seconds: 2),
          text: 'active',
        ),
      ],
    );
    expect(overlay.activeLine(const Duration(seconds: 2))?.text, 'active');
    expect(overlay.activeLine(const Duration(seconds: 3)), isNull);
  });

  testWidgets('caption selector can disable or select a track', (tester) async {
    CaptionTrack? selected;
    const track = CaptionTrack(
      languageCode: 'en',
      name: 'English',
      url: 'https://example.test/captions',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CaptionSelectorSheet(
            tracks: const [track],
            selectedTrack: null,
            onSelected: (value) => selected = value,
          ),
        ),
      ),
    );
    await tester.tap(find.text('English'));
    expect(selected, track);
  });
}
