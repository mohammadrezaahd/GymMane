import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/cloud/cloud_api.dart';
import '../services/cloud/cloud_sync_controller.dart';
import '../services/cloud/cloud_training.dart';
import '../services/cloud/phone_cloud.dart';
import '../state/fit_state.dart';

String cloudCopy(String en, String fa) => fit.language.split(RegExp('[-_]')).first == 'fa' ? fa : en;
String get cloudSectionTitle => cloudCopy('Account & ChatGPT', 'حساب کاربری و ChatGPT');

class CloudAccountPanel extends StatefulWidget {
  const CloudAccountPanel({super.key, this.controller});
  final CloudSyncController? controller;

  @override
  State<CloudAccountPanel> createState() => _CloudAccountPanelState();
}

class _CloudAccountPanelState extends State<CloudAccountPanel> {
  final _name = TextEditingController();
  final _key = TextEditingController();
  final _username = TextEditingController();
  final _password = TextEditingController();
  final _confirmPassword = TextEditingController();
  bool _register = false, _showPassword = false;
  bool get _creating => _register && (!cloud.connected || cloud.legacyAccount);
  CloudSyncController get cloud => widget.controller ?? PhoneCloud.instance.controller;

  @override
  void dispose() {
    _name.dispose();
    _key.dispose();
    _username.dispose();
    _password.dispose();
    _confirmPassword.dispose();
    super.dispose();
  }

  String tr(String en, String fa) => cloudCopy(en, fa);

  Future<bool> _confirm(String title, String detail, String action) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title), content: Text(detail),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('Cancel', 'لغو'))),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(action)),
          ],
        ),
      ) ?? false;

  void _notice(String message) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _open(String url) async {
    try {
      if (!await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication)) {
        _notice(tr('Could not open the link.', 'باز کردن لینک ممکن نبود.'));
      }
    } catch (_) {
      _notice(tr('Could not open the link.', 'باز کردن لینک ممکن نبود.'));
    }
  }

  Future<void> _submitCredentials() async {
    final username = _username.text.trim(), password = _password.text;
    final creating = _creating;
    if (!RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9_.-]{2,31}$').hasMatch(username)) {
      _notice(tr('Choose a username of 3–32 letters or numbers.', 'نام کاربری باید ۳ تا ۳۲ حرف یا عدد لاتین باشد.'));
      return;
    }
    if (password.runes.length < 12 || (creating && password != _confirmPassword.text)) {
      _notice(creating ? tr('Use at least 12 characters and confirm your password.', 'رمز عبور حداقل ۱۲ کاراکتر باشد و تکرار آن یکسان باشد.') :
          tr('Enter your password.', 'رمز عبور خود را وارد کنید.'));
      return;
    }
    if (creating) {
      await cloud.registerWithPassword(username, password, label: _name.text);
    } else {
      await cloud.signInWithPassword(username, password);
    }
    if (!mounted) return;
    if (cloud.connected && !cloud.legacyAccount && !cloud.authFailed && cloud.error == null) {
      TextInput.finishAutofillContext(shouldSave: true);
      _name.clear();
      setState(() { _register = false; _showPassword = false; });
    }
    _password.clear();
    _confirmPassword.clear();
  }

  Widget _credentials(BuildContext context, bool busy) => _panel(
    context,
    cloud.legacyAccount ? tr('Upgrade your existing account', 'ارتقای حساب فعلی') :
        cloud.authFailed && cloud.connected ? tr('Sign in again', 'ورود مجدد') :
        tr('Your account', 'حساب کاربری'),
    [
      if (cloud.legacyAccount)
        Text(tr('Keep your existing data and ChatGPT connection. Set a username and password once, or sign in if you already upgraded on the web.',
            'اطلاعات و اتصال ChatGPT شما حفظ می‌شود. یک بار نام کاربری و رمز عبور تعیین کنید، یا اگر در وب ارتقا داده‌اید وارد شوید.')),
      if (!cloud.connected || cloud.legacyAccount)
        Padding(padding: const EdgeInsets.symmetric(vertical: 12),
          child: SegmentedButton<bool>(
            segments: [
              ButtonSegment(value: false, label: Text(tr('Sign in', 'ورود'))),
              ButtonSegment(value: true, label: Text(cloud.legacyAccount ? tr('Set username', 'تعیین نام کاربری') : tr('Register', 'ثبت‌نام'))),
            ],
            selected: {_creating},
            onSelectionChanged: busy ? null : (values) => setState(() {
              _register = values.single; _password.clear(); _confirmPassword.clear();
            }),
          )),
      AutofillGroup(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (_creating && !cloud.legacyAccount)
          TextField(controller: _name, enabled: !busy, maxLength: 80,
              autofillHints: const [AutofillHints.nickname],
              decoration: InputDecoration(labelText: tr('Display name (optional)', 'نام نمایشی (اختیاری)'))),
        TextField(controller: _username, enabled: !busy, maxLength: 32,
            autocorrect: false, enableSuggestions: false, textDirection: TextDirection.ltr,
            textInputAction: TextInputAction.next,
            autofillHints: const [AutofillHints.username],
            decoration: InputDecoration(labelText: tr('Username', 'نام کاربری'))),
        const SizedBox(height: 8),
        TextField(controller: _password, enabled: !busy, obscureText: !_showPassword,
            autocorrect: false, enableSuggestions: false,
            textDirection: TextDirection.ltr,
            autofillHints: [_creating ? AutofillHints.newPassword : AutofillHints.password],
            decoration: InputDecoration(
              labelText: tr('Password', 'رمز عبور'),
              suffixIcon: IconButton(
                tooltip: _showPassword ? tr('Hide password', 'پنهان کردن رمز') : tr('Show password', 'نمایش رمز'),
                onPressed: busy ? null : () => setState(() => _showPassword = !_showPassword),
                icon: Icon(_showPassword ? Icons.visibility_off : Icons.visibility),
              ),
            )),
        if (_creating) ...[
          const SizedBox(height: 12),
          TextField(controller: _confirmPassword, enabled: !busy, obscureText: !_showPassword,
              autocorrect: false, enableSuggestions: false, textDirection: TextDirection.ltr,
              autofillHints: const [AutofillHints.newPassword],
              decoration: InputDecoration(labelText: tr('Confirm password', 'تکرار رمز عبور'))),
          const SizedBox(height: 8),
          Text(tr('At least 12 characters. Save your password in a password manager; email recovery is not available yet.',
              'حداقل ۱۲ کاراکتر. رمز عبور را در مدیر رمز عبور نگه دارید؛ بازیابی با ایمیل فعلاً فعال نیست.'),
              style: Theme.of(context).textTheme.bodySmall),
        ],
        const SizedBox(height: 16),
        FilledButton(onPressed: busy ? null : _submitCredentials,
            child: Text(_creating ? (cloud.legacyAccount ? tr('Upgrade account', 'ارتقای حساب') : tr('Create account', 'ساخت حساب')) : tr('Sign in', 'ورود'))),
      ])),
    ], icon: Icons.lock_outline,
  );

  Future<void> _resolve(CloudReview review, CloudChoice choice) async {
    final phone = choice == CloudChoice.phone;
    final ok = await _confirm(
      phone ? tr('Use phone data?', 'اطلاعات گوشی مبنا باشد؟') : tr('Use cloud data?', 'اطلاعات ابری مبنا باشد؟'),
      phone
          ? tr('Replace the cloud training copy with this phone’s training data. The previous cloud training copy is saved as a local recovery JSON. Other cloud fields are preserved.',
              'اطلاعات تمرینی Cloud با اطلاعات گوشی جایگزین می‌شود. نسخه قبلی به‌صورت فایل بازیابی روی گوشی ذخیره می‌شود. سایر اطلاعات Cloud حفظ می‌شوند.')
          : tr('Replace training data on this phone with the cloud copy. A recovery JSON of your current phone data is kept before applying. Photos and local files are not deleted.',
              'اطلاعات تمرینی گوشی با نسخه Cloud جایگزین می‌شود. پیش از اعمال، فایل بازیابی اطلاعات گوشی ذخیره می‌شود. عکس‌ها و فایل‌های محلی حذف نمی‌شوند.'),
      tr('Confirm & sync', 'تأیید و همگام‌سازی'),
    );
    if (ok && mounted) await cloud.resolve(choice, review);
  }

  Future<void> _recovery() async {
    try {
      final files = await PhoneCloud.instance.recoveryFiles();
      if (!mounted) return;
      final file = await showDialog<File>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(tr('Recovery backups', 'فایل‌های بازیابی')),
          content: SizedBox(width: 420, child: files.isEmpty
              ? Text(tr('No recovery copies yet.', 'هنوز نسخه بازیابی وجود ندارد.'))
              : ListView.builder(shrinkWrap: true, itemCount: files.length, itemBuilder: (_, i) =>
                  ListTile(
                    leading: const Icon(Icons.description_outlined),
                    title: Text(files[i].uri.pathSegments.last, maxLines: 2, overflow: TextOverflow.ellipsis),
                    onTap: () => Navigator.pop(context, files[i]),
                  ))),
          actions: [TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Close', 'بستن')))],
        ),
      );
      if (file != null) await PhoneCloud.instance.exportRecovery(file);
    } catch (_) {
      _notice(tr('Could not export the recovery copy.', 'خروجی گرفتن از نسخه بازیابی ممکن نبود.'));
    }
  }

  Widget _panel(BuildContext context, String title, List<Widget> children, {IconData? icon}) => Card(
    margin: const EdgeInsets.only(bottom: 12),
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          if (icon != null) ...[Icon(icon, size: 22), const SizedBox(width: 10)],
          Expanded(child: Text(title, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700))),
        ]),
        const SizedBox(height: 12),
        ...children,
      ]),
    ),
  );

  Widget _counts(BuildContext context, String label, TrainingCounts counts) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(label, style: Theme.of(context).textTheme.titleSmall),
      const SizedBox(height: 4),
      Text(tr('${counts.routines} routines · ${counts.programs} programs · ${counts.workouts} workouts · ${counts.exercises} custom exercises',
          '${counts.routines} روتین · ${counts.programs} برنامه · ${counts.workouts} تمرین · ${counts.exercises} حرکت سفارشی')),
    ]),
  );

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: cloud,
    builder: (context, _) {
      final busy = cloud.busy || !cloud.initialized;
      final review = cloud.review;
      final colors = Theme.of(context).colorScheme;
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _panel(context, tr('coahOS Cloud', 'فضای ابری coahOS'), [
          Text(tr('Your phone works offline. Optional sync shares routines, programs, completed workouts, custom exercises, equipment, bodyweight and training settings with your private account.',
              'گوشی بدون اینترنت کار می‌کند. همگام‌سازی اختیاری، روتین‌ها، برنامه‌ها، تمرین‌های ثبت‌شده، حرکات سفارشی، تجهیزات، وزن بدن و تنظیمات تمرینی را به حساب خصوصی شما منتقل می‌کند.')),
          const SizedBox(height: 8),
          Text(tr('Photos, media files, nutrition, health records and other device settings remain local. Sync runs while the app is open or when it returns to the foreground.',
              'عکس‌ها، فایل‌ها، تغذیه، اطلاعات سلامت و تنظیمات دیگر دستگاه محلی می‌مانند. همگام‌سازی هنگام باز بودن برنامه یا بازگشت به آن انجام می‌شود.'),
              style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 12),
          if (busy) const LinearProgressIndicator(),
          const SizedBox(height: 8),
          Text(cloud.message, key: const ValueKey('cloud-status')),
          if (cloud.error != null) ...[
            const SizedBox(height: 8),
            Text(cloud.error!, style: TextStyle(color: colors.error)),
          ],
        ], icon: Icons.cloud_outlined),
        if (!cloud.connected || cloud.legacyAccount || cloud.authFailed)
          _credentials(context, busy),
        if (!cloud.connected) ...[
          Card(child: ExpansionTile(
            title: Text(tr('Existing 0.3.0 account?', 'حساب نسخه ۰.۳.۰ دارید؟')),
            subtitle: Text(tr('Use the old key once to upgrade.', 'فقط یک بار با کلید قبلی وارد شوید.')),
            childrenPadding: const EdgeInsets.all(16),
            children: [
              TextField(controller: _key, enabled: !busy, obscureText: true,
                  autocorrect: false, enableSuggestions: false, maxLength: 46,
                  textDirection: TextDirection.ltr,
                  decoration: InputDecoration(labelText: tr('Legacy account key', 'کلید حساب قبلی'))),
              OutlinedButton(onPressed: busy ? null : () async {
                final key = _key.text; _key.clear(); await cloud.signIn(key);
                if (mounted && cloud.legacyAccount) setState(() => _register = true);
              }, child: Text(tr('Use existing account', 'استفاده از حساب قبلی'))),
              if (cloud.error != null)
                TextButton(onPressed: busy ? null : () async {
                  if (await _confirm(tr('Clear saved connection?', 'اتصال ذخیره‌شده پاک شود؟'),
                      tr('Local training data stays on this device.', 'اطلاعات تمرینی روی گوشی باقی می‌ماند.'),
                      tr('Clear connection', 'پاک کردن اتصال'))) await cloud.disconnect();
                }, child: Text(tr('Clear saved connection', 'پاک کردن اتصال ذخیره‌شده'))),
            ],
          )),
        ] else ...[
          _panel(context, cloud.label ?? tr('Signed in', 'وارد شده'), [
            if (cloud.username != null) Text(tr('Username: ${cloud.username}', 'نام کاربری: ${cloud.username}')),
            Text(tr('Cloud revision: ${cloud.revision ?? "—"}', 'نسخه اطلاعات Cloud: ${cloud.revision ?? "—"}')),
            const SizedBox(height: 8),
            Text(cloud.enabled ? tr('Automatic sync enabled', 'همگام‌سازی خودکار فعال است') : tr('Automatic sync paused', 'همگام‌سازی خودکار غیرفعال است')),
            if (review != null) ...[
              const Divider(height: 24),
              Text(review.initial ? tr('First sync: choose a starting copy', 'اولین همگام‌سازی: نسخه مبنا را انتخاب کنید') :
                  tr('Conflict: review both copies', 'تعارض: هر دو نسخه را بررسی کنید'),
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(color: colors.primary)),
              _counts(context, tr('This phone', 'این گوشی'), review.localCounts),
              _counts(context, tr('Cloud', 'فضای ابری'), review.remoteCounts),
              FilledButton(onPressed: busy ? null : () => _resolve(review, CloudChoice.phone),
                  child: Text(tr('Use phone data', 'استفاده از اطلاعات گوشی'))),
              OutlinedButton(onPressed: busy ? null : () => _resolve(review, CloudChoice.cloud),
                  child: Text(tr('Use cloud data', 'استفاده از اطلاعات Cloud'))),
            ],
            const SizedBox(height: 8),
            FilledButton.icon(onPressed: busy ? null : () => cloud.syncNow(),
                icon: const Icon(Icons.sync), label: Text(cloud.enabled ? tr('Sync now', 'همگام‌سازی اکنون') : tr('Review & enable sync', 'بررسی و فعال‌سازی همگام‌سازی'))),
            if (cloud.enabled)
              OutlinedButton(onPressed: busy ? null : cloud.pauseSync, child: Text(tr('Pause sync', 'توقف همگام‌سازی'))),
            TextButton(onPressed: busy ? null : cloud.refreshAccount, child: Text(tr('Refresh account', 'به‌روزرسانی وضعیت حساب'))),
            TextButton(onPressed: busy ? null : () async {
              if (await _confirm(tr('Sign out of this phone?', 'از حساب روی گوشی خارج شوید؟'),
                  tr('Local training and cloud data stay available. ChatGPT grants remain active. A different account requires a new first-sync review.',
                      'اطلاعات گوشی و فضای ابری باقی می‌مانند. دسترسی ChatGPT فعال می‌ماند. اتصال حساب دیگر نیاز به بررسی مجدد دارد.'),
                  tr('Sign out', 'خروج'))) await cloud.disconnect();
            }, child: Text(tr('Sign out', 'خروج'))),
          ], icon: Icons.account_circle_outlined),
        ],
        _panel(context, 'ChatGPT', [
          if (cloud.connected) Text(cloud.grants == null
              ? tr('Refresh account to check active grants.', 'برای مشاهده دسترسی‌ها وضعیت حساب را به‌روزرسانی کنید.')
              : tr('${cloud.grants} active authorization(s)', '${cloud.grants} دسترسی فعال')),
          const SizedBox(height: 8),
          Text(tr('Add coahOS as a custom MCP app in ChatGPT using OAuth / CIMD. Sign in with your coahOS username and password on the consent page. ChatGPT can use your saved cloud training data even when the phone app is closed.',
              'coahOS را با OAuth / CIMD به‌عنوان MCP سفارشی در ChatGPT اضافه کنید و در صفحه تأیید دسترسی با نام کاربری و رمز عبور coahOS وارد شوید. ChatGPT حتی با بسته بودن برنامه به اطلاعات تمرینی ابری دسترسی دارد.')),
          const SizedBox(height: 10),
          const SelectableText(cloudMcpUrl, textDirection: TextDirection.ltr),
          OutlinedButton.icon(
            onPressed: () async {
              await Clipboard.setData(const ClipboardData(text: cloudMcpUrl));
              _notice(tr('MCP URL copied.', 'آدرس MCP کپی شد.'));
            },
            icon: const Icon(Icons.copy), label: Text(tr('Copy MCP URL', 'کپی آدرس MCP')),
          ),
          FilledButton.icon(onPressed: () => _open('https://chatgpt.com/plugins'),
              icon: const Icon(Icons.open_in_new), label: Text(tr('Open ChatGPT plugins', 'باز کردن پلاگین‌های ChatGPT'))),
          if (cloud.connected)
            TextButton(onPressed: busy ? null : () async {
              if (await _confirm(tr('Revoke ChatGPT access?', 'دسترسی ChatGPT لغو شود؟'),
                  tr('All ChatGPT authorizations for this account are revoked. Training data is not deleted.',
                      'همه دسترسی‌های ChatGPT این حساب لغو می‌شوند. اطلاعات تمرینی حذف نمی‌شوند.'),
                  tr('Revoke access', 'لغو دسترسی'))) await cloud.revokeChatGPT();
            }, child: Text(tr('Revoke ChatGPT authorizations', 'لغو دسترسی‌های ChatGPT'))),
        ], icon: Icons.auto_awesome_outlined),
        _panel(context, tr('Data & recovery', 'اطلاعات و بازیابی'), [
          OutlinedButton.icon(onPressed: busy ? null : _recovery,
              icon: const Icon(Icons.backup_outlined), label: Text(tr('Export recovery backups', 'خروجی نسخه‌های بازیابی'))),
          TextButton(onPressed: () => _open('$cloudOrigin/account'), child: Text(tr('Manage cloud account on web', 'مدیریت حساب Cloud در وب'))),
        ], icon: Icons.folder_open_outlined),
      ]);
    },
  );
}
