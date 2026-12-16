import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// Under a "Diskon membership" price row: what the discount is for.
class MembershipDiscountNote extends StatelessWidget {
  const MembershipDiscountNote({super.key});

  @override
  Widget build(BuildContext context) => const Padding(
        padding: EdgeInsets.only(bottom: 6),
        child: Text(
          'Hanya untuk produk 3D (via prompt & siap print), tidak termasuk jasa dan produk jadi.',
          style: TextStyle(fontSize: 11, color: AppColors.textSecondary),
        ),
      );
}
