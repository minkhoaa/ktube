import 'package:flutter/material.dart';

class QualitySelectorSheet extends StatelessWidget {
  final List<String> availableQualities;
  final String? selectedQuality;
  final ValueChanged<String> onQualitySelected;

  const QualitySelectorSheet({
    super.key,
    required this.availableQualities,
    this.selectedQuality,
    required this.onQualitySelected,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: Color(0xFF1E1E1E),
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      child: SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 16, 20, 12),
              child: Text(
                'Chất lượng video',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            const Divider(color: Colors.white12, height: 1),
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: availableQualities.length,
                itemBuilder: (context, index) {
                  final quality = availableQualities[index];
                  final isSelected = quality == selectedQuality;
                  return ListTile(
                    title: Text(
                      quality,
                      style: TextStyle(
                        color: isSelected ? Colors.redAccent : Colors.white,
                        fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                      ),
                    ),
                    trailing: isSelected
                        ? const Icon(Icons.check_rounded, color: Colors.redAccent)
                        : null,
                    onTap: () {
                      onQualitySelected(quality);
                      Navigator.pop(context);
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
