import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../providers/auth_controller.dart';
import '../../services/auth_service.dart' show ApiException;
import '../../services/customer_agreement_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/gradient_button.dart';

/// Persetujuan Customer: after login / register / Google, a customer must read
/// the admin's terms to the end and tick "Saya setuju" before [child] (the
/// app) opens. Declining logs out. Asked again whenever the admin changes the
/// text. Sellers and admins are never asked (the backend says not required).
class CustomerAgreementGate extends StatefulWidget {
  final Widget child;

  const CustomerAgreementGate({super.key, required this.child});

  @override
  State<CustomerAgreementGate> createState() => _CustomerAgreementGateState();
}

class _CustomerAgreementGateState extends State<CustomerAgreementGate> {
  AgreementStatus? _status;
  String? _error;
  String? _checkedFor;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final token = context.read<AuthController>().token;
    // Once per session (token) — not on every rebuild.
    if (token != null && token != _checkedFor) {
      _checkedFor = token;
      _load();
    }
  }

  Future<void> _load() async {
    final token = context.read<AuthController>().token;
    if (token == null) return;
    setState(() {
      _status = null;
      _error = null;
    });
    try {
      final status = await CustomerAgreementService.status(token: token);
      if (!mounted) return;
      setState(() => _status = status);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) setState(() => _error = 'Tidak dapat memuat persetujuan. Periksa koneksi internet kamu.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final status = _status;
    if (status != null && !status.required) return widget.child;
    if (status != null) {
      return CustomerAgreementScreen(
        status: status,
        onAccepted: () => setState(() => _status = AgreementStatus.notRequired),
        onReload: _load,
      );
    }
    return Scaffold(
      body: Center(
        child: _error == null
            ? const CircularProgressIndicator()
            : Padding(
                padding: const EdgeInsets.all(28),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.wifi_off_rounded, size: 40, color: AppColors.textSecondary),
                    const SizedBox(height: 12),
                    Text(_error!, textAlign: TextAlign.center, style: const TextStyle(color: AppColors.textSecondary)),
                    const SizedBox(height: 16),
                    FilledButton(onPressed: _load, child: const Text('Coba Lagi')),
                    TextButton(onPressed: () => context.read<AuthController>().logout(), child: const Text('Keluar')),
                  ],
                ),
              ),
      ),
    );
  }
}

/// The terms, scrolled to the end, then "Saya telah membaca dan menyetujui…".
class CustomerAgreementScreen extends StatefulWidget {
  final AgreementStatus status;
  final VoidCallback onAccepted;
  final Future<void> Function() onReload;

  const CustomerAgreementScreen({super.key, required this.status, required this.onAccepted, required this.onReload});

  @override
  State<CustomerAgreementScreen> createState() => _CustomerAgreementScreenState();
}

class _CustomerAgreementScreenState extends State<CustomerAgreementScreen> {
  final _scroll = ScrollController();
  bool _reachedEnd = false;
  bool _agreed = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_checkEnd);
    // Short text that fits on screen needs no scrolling.
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkEnd());
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _checkEnd() {
    if (_reachedEnd || !_scroll.hasClients) return;
    final p = _scroll.position;
    if (p.pixels >= p.maxScrollExtent - 24) setState(() => _reachedEnd = true);
  }

  Future<void> _accept() async {
    final auth = context.read<AuthController>();
    final token = auth.token;
    final hash = widget.status.hash;
    if (token == null || hash == null) return;
    setState(() => _saving = true);
    try {
      await CustomerAgreementService.accept(token: token, hash: hash);
      if (mounted) widget.onAccepted();
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
      // The admin may have just changed the text: show the new one.
      if (e.message.contains('diperbarui')) await widget.onReload();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Gagal menyimpan persetujuan. Coba lagi.')));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _decline() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Tidak menyetujui?'),
        content: const Text('Kamu perlu menyetujui persetujuan ini untuk menggunakan aplikasi. Kamu akan keluar dari akun.'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Kembali')),
          TextButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Keluar')),
        ],
      ),
    );
    if (ok == true && mounted) await context.read<AuthController>().logout();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.status;
    return PopScope(
      canPop: false,
      child: Scaffold(
        backgroundColor: AppColors.background,
        body: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Persetujuan Pengguna',
                      style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: AppColors.textPrimary),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      s.isUpdate
                          ? 'Persetujuan kami telah diperbarui. Baca sampai selesai lalu setujui untuk melanjutkan.'
                          : 'Baca sampai selesai lalu setujui untuk mulai menggunakan aplikasi.',
                      style: const TextStyle(fontSize: 13, color: AppColors.textSecondary, height: 1.35),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Container(
                  margin: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: Scrollbar(
                    controller: _scroll,
                    thumbVisibility: true,
                    child: ListView(
                      controller: _scroll,
                      padding: const EdgeInsets.fromLTRB(18, 16, 18, 24),
                      children: [
                        for (final section in s.sections) ...[
                          Text(
                            section.title,
                            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: AppColors.textPrimary),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            section.content,
                            style: const TextStyle(fontSize: 13.5, color: AppColors.textPrimary, height: 1.5),
                          ),
                          const SizedBox(height: 18),
                        ],
                        const Center(
                          child: Text('— Akhir persetujuan —', style: TextStyle(fontSize: 12, color: AppColors.textFaint)),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 16, 0),
                child: CheckboxListTile(
                  value: _agreed,
                  onChanged: _reachedEnd && !_saving ? (v) => setState(() => _agreed = v ?? false) : null,
                  controlAffinity: ListTileControlAffinity.leading,
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: const Text(
                    'Saya telah membaca dan menyetujui seluruh isi persetujuan di atas.',
                    style: TextStyle(fontSize: 13, color: AppColors.textPrimary),
                  ),
                  subtitle: _reachedEnd
                      ? null
                      : const Text(
                          'Gulir sampai bawah untuk bisa mencentang.',
                          style: TextStyle(fontSize: 11.5, color: AppColors.orangeDeep),
                        ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 4),
                child: GradientButton(
                  label: _saving ? 'Menyimpan...' : 'Setuju & Lanjutkan',
                  icon: Icons.check_circle_outline_rounded,
                  onPressed: _agreed && !_saving ? _accept : null,
                ),
              ),
              Center(
                child: TextButton(
                  onPressed: _saving ? null : _decline,
                  child: const Text('Tidak Setuju & Keluar', style: TextStyle(color: AppColors.textSecondary)),
                ),
              ),
              const SizedBox(height: 6),
            ],
          ),
        ),
      ),
    );
  }
}
