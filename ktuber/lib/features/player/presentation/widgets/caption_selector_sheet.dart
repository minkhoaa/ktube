import 'package:flutter/material.dart';
import '../../../../core/innertube/models/caption_track.dart';
import '../../../../core/theme/yt_theme.dart';

import 'player_more_options_sheet.dart';

class CaptionSelectorSheet extends StatelessWidget {
  final List<CaptionTrack> tracks;
  final CaptionTrack? selectedTrack;
  final CaptionTrack? secondaryTrack;
  final bool secondaryLoading;
  final bool secondaryError;
  final ValueChanged<CaptionTrack?>? onSecondarySelected;
  final double captionFontScale;
  final ValueChanged<double>? onFontScale;
  final double captionBgOpacity;
  final ValueChanged<double>? onBgOpacity;
  final ValueChanged<CaptionTrack?> onSelected;
  const CaptionSelectorSheet({
    super.key,
    required this.tracks,
    required this.selectedTrack,
    required this.onSelected,
    this.secondaryTrack,
    this.secondaryLoading = false,
    this.secondaryError = false,
    this.onSecondarySelected,
    this.captionFontScale = 1,
    this.onFontScale,
    this.captionBgOpacity = .75,
    this.onBgOpacity,
  });

  @override
  Widget build(BuildContext context) {
    final translatableBase =
        (selectedTrack != null &&
            !selectedTrack!.isTranslated &&
            selectedTrack!.isTranslatable &&
            selectedTrack!.url.isNotEmpty)
        ? selectedTrack!
        : tracks
              .where((t) => t.isTranslatable && t.url.isNotEmpty)
              .firstOrNull;
    final nativeCodes = tracks.map((t) => t.languageCode).toSet();
    final p = context.palette;
    final brightness = Theme.of(context).brightness;
    return PlayerSheet(
      title: 'Phụ đề',
      children: [
        PlayerOption(
          label: 'Tắt phụ đề',
          selected: selectedTrack == null,
          onTap: () {
            onSelected(null);
            Navigator.pop(context);
          },
        ),
        if (onFontScale != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            child: Wrap(
              alignment: WrapAlignment.center,
              spacing: 6,
              children: [
                for (final (scale, label) in const [
                  (0.85, 'Nhỏ'),
                  (1.0, 'Vừa'),
                  (1.25, 'Lớn'),
                  (1.5, 'Rất lớn'),
                ])
                  ChoiceChip(
                    showCheckmark: false,
                    side: BorderSide.none,
                    shape: const StadiumBorder(),
                    selectedColor: p.selectBg,
                    backgroundColor: p.chipBackground(brightness),
                    labelStyle: TextStyle(
                      color: captionFontScale == scale
                          ? p.selectFg
                          : p.inkPrimary,
                      fontWeight: FontWeight.w600,
                    ),
                    label: Text('$label ${scale}x'),
                    selected: captionFontScale == scale,
                    onSelected: (_) => onFontScale!(scale),
                  ),
              ],
            ),
          ),
        if (onBgOpacity != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Độ đậm nền phụ đề'),
                Wrap(
                  spacing: 6,
                  children: [
                    for (final opacity in const [0.0, .4, .75, 1.0])
                      ChoiceChip(
                        label: Text('${(opacity * 100).round()}%'),
                        selected: captionBgOpacity == opacity,
                        onSelected: (_) => onBgOpacity!(opacity),
                      ),
                  ],
                ),
              ],
            ),
          ),
        if (selectedTrack != null &&
            onSecondarySelected != null &&
            (tracks.length >= 2 || translatableBase != null))
          ExpansionTile(
            title: const Text('Phụ đề phụ (Song ngữ)'),
            subtitle: Text(
              secondaryLoading
                  ? 'Đang tải…'
                  : secondaryError
                  ? 'Không thể tải phụ đề phụ · Chọn lại để thử'
                  : secondaryTrack?.name ?? 'Tắt',
            ),
            children: [
              PlayerOption(
                label: 'Tắt',
                selected: secondaryTrack == null,
                onTap: () => onSecondarySelected!(null),
              ),
              for (final track in tracks)
                if (track.url != selectedTrack?.url)
                  PlayerOption(
                    label: track.name.isEmpty ? track.languageCode : track.name,
                    selected: track.url == secondaryTrack?.url,
                    onTap: () => onSecondarySelected!(track),
                  ),
              if (translatableBase != null) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      'Dịch tự động (Phụ đề phụ)',
                      style: TextStyle(
                        color: p.inkSecondary,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
                for (final (code, name)
                    in CaptionTrack.commonTranslationLanguages)
                  if (code != selectedTrack?.languageCode &&
                      !nativeCodes.contains(code))
                    Builder(
                      builder: (_) {
                        final translated = translatableBase.translatedTo(
                          code,
                          name,
                        );
                        return PlayerOption(
                          label: name,
                          detail: 'Dịch tự động',
                          selected: secondaryTrack?.url == translated.url,
                          onTap: () => onSecondarySelected!(translated),
                        );
                      },
                    ),
              ],
            ],
          ),
        if (translatableBase != null)
          ExpansionTile(
            title: const Text('Dịch tự động'),
            subtitle: Text(
              selectedTrack?.isTranslated == true
                  ? selectedTrack!.name
                  : 'Dịch từ ${translatableBase.name.isEmpty ? translatableBase.languageCode : translatableBase.name}',
            ),
            children: [
              for (final (code, name)
                  in CaptionTrack.commonTranslationLanguages)
                Builder(
                  builder: (_) {
                    final translated = translatableBase.translatedTo(
                      code,
                      name,
                    );
                    return PlayerOption(
                      label: name,
                      detail: 'Dịch tự động',
                      selected: selectedTrack?.url == translated.url,
                      onTap: () {
                        onSelected(translated);
                        Navigator.pop(context);
                      },
                    );
                  },
                ),
            ],
          ),
        for (final track in tracks)
          PlayerOption(
            label: track.name.isEmpty ? track.languageCode : track.name,
            detail: track.isAutoGenerated ? 'Tạo tự động' : null,
            selected: selectedTrack?.url == track.url,
            onTap: () {
              onSelected(track);
              Navigator.pop(context);
            },
          ),
      ],
    );
  }
}
