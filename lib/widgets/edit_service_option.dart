import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// "Gunakan jasa edit" — the store edits the 3D model and prices that work;
/// the order is paid once the customer agrees to that price. Optional, unless
/// the admin's Aturan Jasa Edit requires it for this kategori and colour type
/// ([required]). Used on the prompt screen and when sending a ready-to-print file.
class EditServiceOption extends StatelessWidget {
  final bool value;
  final ValueChanged<bool> onChanged;
  final String description;

  /// Required by the admin's rules: the customer can't go on without it.
  final bool required;

  /// Set after a submit without it while [required] — the box turns red.
  final bool showError;

  const EditServiceOption({
    super.key,
    required this.value,
    required this.onChanged,
    required this.description,
    this.required = false,
    this.showError = false,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: value ? AppColors.purple.withValues(alpha: 0.07) : Colors.transparent,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => onChanged(!value),
        child: Container(
          padding: const EdgeInsets.fromLTRB(4, 8, 12, 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: showError && !value ? Colors.red : (value ? AppColors.purple : AppColors.border)),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Checkbox(
                value: value,
                activeColor: AppColors.purple,
                onChanged: (v) => onChanged(v ?? false),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        required ? 'Gunakan jasa edit (wajib)' : 'Gunakan jasa edit (opsional)',
                        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        description,
                        style: const TextStyle(fontSize: 12, height: 1.35, color: AppColors.textSecondary),
                      ),
                      if (required && showError && !value) ...[
                        const SizedBox(height: 4),
                        const Text(
                          'Pesanan ini wajib memakai jasa edit. Centang untuk melanjutkan.',
                          style: TextStyle(fontSize: 12, color: Colors.red),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
