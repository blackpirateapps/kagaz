import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';

import '../vault/driver.dart';
import '../vault/models.dart';
import '../vault/invitation.dart';
import '../vault/platform.dart';
import 'design.dart';
import 'screen_history.dart';

enum _UnlockMethod { device, pin, passphrase }

class AccountGate extends StatefulWidget {
  const AccountGate({
    super.key,
    required this.driver,
    required this.stage,
    this.invite,
  });
  final VaultDriver driver;
  final VaultStage stage;
  final String? invite;
  @override
  State<AccountGate> createState() => _AccountGateState();
}

class _AccountGateState extends State<AccountGate> {
  late final _invite = TextEditingController(text: widget.invite);
  final _username = TextEditingController();
  final _accountPassword = TextEditingController();
  final _accountConfirmation = TextEditingController();
  final _password = TextEditingController();
  final _pin = TextEditingController();
  final _confirmation = TextEditingController();
  late bool _withInvite = widget.invite != null;
  late bool _withUsername = _withInvite || !driver.supportsPasskeys;
  bool _busy = false, _saved = false, _restoreFailed = false;
  bool _showPassphraseSync = false;
  _UnlockMethod? _chosenUnlock;
  String? _recovery, _error;

  VaultDriver get driver => widget.driver;

  @override
  void dispose() {
    _invite.dispose();
    _username.dispose();
    _accountPassword.dispose();
    _accountConfirmation.dispose();
    _password.dispose();
    _pin.dispose();
    _confirmation.dispose();
    super.dispose();
  }

  void _chooseUnlock(_UnlockMethod method) => setState(() {
    _chosenUnlock = method;
    _error = null;
    _showPassphraseSync = false;
    _password.clear();
    _pin.clear();
  });

  Future<void> _submitAppPin() => run(() {
    final pin = _pin.text;
    _pin.clear();
    return driver.unlockAppPin(pin);
  });

  Future<void> run(Future<void> Function() operation) async {
    if (_busy) return;
    setState(() {
      _error = null;
      _busy = true;
      _showPassphraseSync = false;
    });
    try {
      await operation();
    } on VaultException catch (error) {
      if (mounted)
        setState(() {
          _error = error.message;
          _restoreFailed = true;
          _showPassphraseSync = widget.stage == VaultStage.locked &&
              (error.code == 'wrong_password' ||
                  error.code == 'passphrase_sync_needed');
        });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _chooseSignIn({bool invite = false, bool username = false}) {
    setState(() {
      _withInvite = invite;
      _withUsername = username;
      _error = null;
      if (!invite) _invite.clear();
      _username.clear();
      _accountPassword.clear();
      _accountConfirmation.clear();
    });
  }

  Future<void> _submitSignIn() => run(() async {
    final invite = _withInvite ? invitationCode(_invite.text) : null;
    if (_withInvite && invite == null) {
      throw const VaultException('Enter a valid invitation code or link.');
    }
    if (_withUsername) {
      final name = _username.text.trim();
      final password = _accountPassword.text;
      if (name.isEmpty || password.isEmpty) {
        throw const VaultException('Enter your username and account password.');
      }
      if (_withInvite && password != _accountConfirmation.text) {
        throw const VaultException('The two account passwords do not match.');
      }
      if (_withInvite && password.runes.length < 15) {
        throw const VaultException(
          'Use at least 15 characters for your account password.',
        );
      }
      await driver.signInWithPassword(name, password, invite: invite);
    } else {
      await driver.signIn(invite: invite);
    }
    if (mounted) {
      _invite.clear();
      _username.clear();
      _accountPassword.clear();
      _accountConfirmation.clear();
    }
  });

  List<Widget> _signInControls(BuildContext context, Palette p) {
    if (!_withInvite && !_withUsername) {
      return [
        CupertinoButton.filled(
          onPressed: _busy ? null : _submitSignIn,
          child: const Text('Sign in with passkey'),
        ),
        CupertinoButton(
          onPressed: _busy ? null : () => _chooseSignIn(username: true),
          child: const Text('Sign in with username'),
        ),
        CupertinoButton(
          onPressed: _busy
              ? null
              : () => _chooseSignIn(invite: true, username: true),
          child: const Text('Create account with invite'),
        ),
      ];
    }
    return [
      if (_withInvite) ...[
        secretField(
          context,
          _invite,
          'Invitation code or link',
          obscure: false,
        ),
        const SizedBox(height: 10),
      ],
      if (_withUsername) ...[
        secretField(context, _username, 'Username', obscure: false),
        const SizedBox(height: 10),
        secretField(
          context,
          _accountPassword,
          'Account password',
          onSubmitted: _withInvite || _busy ? null : _submitSignIn,
        ),
        if (_withInvite) ...[
          const SizedBox(height: 10),
          secretField(
            context,
            _accountConfirmation,
            'Confirm account password',
            onSubmitted: _busy ? null : _submitSignIn,
          ),
          const SizedBox(height: 8),
          Text(
            'Use at least 15 characters. You’ll choose a separate passphrase for your vault after signup.',
            style: TextStyle(color: p.secondary, fontSize: 14),
          ),
        ],
        const SizedBox(height: 12),
        CupertinoButton.filled(
          onPressed: _busy ? null : _submitSignIn,
          child: Text(_withInvite ? 'Create Account' : 'Sign In'),
        ),
        if (_withInvite && driver.supportsPasskeys)
          CupertinoButton(
            onPressed: _busy ? null : () => _chooseSignIn(invite: true),
            child: const Text('Register with passkey'),
          ),
      ] else ...[
        CupertinoButton.filled(
          onPressed: _busy ? null : _submitSignIn,
          child: const Text('Register Passkey'),
        ),
        CupertinoButton(
          onPressed: _busy
              ? null
              : () => _chooseSignIn(invite: true, username: true),
          child: const Text('Register with username'),
        ),
      ],
      if (driver.supportsPasskeys || _withInvite)
        CupertinoButton(
          onPressed: _busy
              ? null
              : () => _chooseSignIn(username: !driver.supportsPasskeys),
          child: const Text('Back'),
        )
      else
        CupertinoButton(
          onPressed: _busy
              ? null
              : () => _chooseSignIn(invite: true, username: true),
          child: const Text('Create account with invite'),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette(context);
    final stage = widget.stage;
    final locked = stage == VaultStage.locked;
    final unlock = _chosenUnlock ?? (driver.screenLockEnabled
        ? _UnlockMethod.device
        : driver.appPinEnabled
        ? _UnlockMethod.pin
        : _UnlockMethod.passphrase);
    final useScreenLock = locked && unlock == _UnlockMethod.device;
    final usePin = locked && unlock == _UnlockMethod.pin;
    final setup = stage == VaultStage.setup;
    final starting = stage == VaultStage.starting;
    final title = switch (stage) {
      VaultStage.starting || VaultStage.signedOut => 'Kagaz',
      VaultStage.setup =>
        _recovery == null ? 'Create Vault' : 'Save Your Recovery Key',
      _ => 'Unlock Vault',
    };
    return CupertinoPageScaffold(
      backgroundColor: p.canvas,
      child: SafeArea(
        child: LayoutBuilder(
          builder: (context, limits) => ReadableWidth(
            maxWidth: 468,
            child: ListView(
              padding: EdgeInsets.fromLTRB(
                24,
                limits.maxHeight < 540 ? 26 : 62,
                24,
                30,
              ),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              children: [
                const Align(
                  alignment: Alignment.centerLeft,
                  child: IconTile(
                    CupertinoIcons.lock_shield,
                    TileTone.blue,
                    size: 72,
                  ),
                ),
                const SizedBox(height: 17),
                Semantics(
                  header: true,
                  child: Text(
                    title,
                    style: TextStyle(
                      fontSize: 36,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -1.2,
                      color: p.label,
                    ),
                  ),
                ),
                const SizedBox(height: 9),
                Text(switch (stage) {
                  VaultStage.starting => 'Opening Kagaz…',
                  VaultStage.signedOut => 'A private vault for your documents.',
                  VaultStage.setup =>
                    _recovery == null
                        ? 'Choose a unique vault passphrase with at least 16 characters. Keep it separate from your account password.'
                        : 'Write this key down and store it somewhere safe. You need both account access and this key to recover a forgotten passphrase.',
                  VaultStage.locked when useScreenLock =>
                    'Use this device’s screen lock to open your vault.',
                  VaultStage.locked when usePin =>
                    'Enter your App PIN to open your vault.',
                  _ => 'Enter your vault passphrase to decrypt your documents on this device.',
                }, style: TextStyle(color: p.secondary, fontSize: 16)),
                const SizedBox(height: 25),
                if (_error case final message?) ErrorText(message),
                if (starting)
                  if (driver.syncError case final message?) ...[
                    ErrorText(message),
                    CupertinoButton.filled(
                      onPressed: _busy ? null : () => run(driver.start),
                      child: const Text('Retry'),
                    ),
                  ] else ...[
                    const CupertinoActivityIndicator(),
                    if (_restoreFailed)
                      CupertinoButton(
                        onPressed: () => run(driver.start),
                        child: const Text('Retry'),
                      ),
                  ],
                if (stage == VaultStage.signedOut)
                  ..._signInControls(context, p),
                if (useScreenLock)
                  CupertinoButton.filled(
                    onPressed: _busy ? null : () => run(driver.unlockScreenLock),
                    child: const Text('Unlock with device screen lock'),
                  ),
                if (usePin) ...[
                  secretField(
                    context, _pin, 'App PIN', numeric: true,
                    onSubmitted: _busy ? null : _submitAppPin,
                  ),
                  const SizedBox(height: 13),
                  CupertinoButton.filled(
                    onPressed: _busy ? null : _submitAppPin,
                    child: const Text('Unlock with App PIN'),
                  ),
                ],
                if ((locked && unlock == _UnlockMethod.passphrase) ||
                    (setup && _recovery == null)) ...[
                  secretField(context, _password, 'Vault passphrase'),
                  if (setup) ...[
                    const SizedBox(height: 9),
                    secretField(context, _confirmation, 'Confirm passphrase'),
                  ],
                  const SizedBox(height: 13),
                  CupertinoButton.filled(
                    onPressed: _busy
                        ? null
                        : () => run(() async {
                            if (locked) {
                              await driver.unlock(_password.text);
                            } else {
                              validatePassword(
                                _password.text,
                                _confirmation.text,
                              );
                              final key = await driver.prepareSetup(
                                _password.text,
                              );
                              if (mounted) setState(() => _recovery = key);
                            }
                            if (mounted) {
                              _password.clear();
                              _confirmation.clear();
                            }
                          }),
                    child: Text(locked ? 'Unlock' : 'Continue'),
                  ),
                ],
                if (locked) ...[
                  if (_showPassphraseSync)
                    CupertinoButton(
                      onPressed: _busy ? null : () => run(() async {
                        await driver.syncPassphrase();
                        await driver.unlock(_password.text);
                      }),
                      child: const Text('Sync passphrase and retry'),
                    ),
                  if (driver.biometricEnabled)
                    CupertinoButton(
                      onPressed: _busy
                          ? null
                          : () => run(driver.unlockBiometric),
                      child: const Text('Unlock with biometrics'),
                    ),
                  if (driver.screenLockEnabled && !useScreenLock)
                    CupertinoButton(
                      onPressed: _busy
                          ? null
                          : () => _chooseUnlock(_UnlockMethod.device),
                      child: const Text('Use device screen lock'),
                    ),
                  if (driver.appPinEnabled && !usePin)
                    CupertinoButton(
                      onPressed: _busy ? null : () => _chooseUnlock(_UnlockMethod.pin),
                      child: const Text('Use App PIN'),
                    ),
                  if (useScreenLock || usePin)
                    CupertinoButton(
                      onPressed: _busy ? null : () => _chooseUnlock(_UnlockMethod.passphrase),
                      child: const Text('Use vault passphrase'),
                    ),
                  CupertinoButton(
                    onPressed: _busy
                        ? null
                        : () => Navigator.of(context).push(
                            CupertinoPageRoute<void>(
                              builder: (_) =>
                                  ChangePassword(driver, recovery: true),
                            ),
                          ),
                    child: const Text('Use recovery key'),
                  ),
                ],
                if (setup && _recovery != null) ...[
                  _RecoveryKeyCard(
                    keyText: _recovery!,
                    saved: _saved,
                    copyEnabled: !_busy,
                    onSaved: _busy
                        ? null
                        : (value) => setState(() => _saved = value),
                  ),
                  const SizedBox(height: 12),
                  CupertinoButton.filled(
                    onPressed: !_saved || _busy
                        ? null
                        : () => run(driver.finishSetup),
                    child: const Text('Open Vault'),
                  ),
                ],
                if (locked || setup)
                  CupertinoButton(
                    onPressed: _busy ? null : () => run(driver.signOut),
                    child: const Text('Sign Out'),
                  ),
                if (_busy)
                  const Padding(
                    padding: EdgeInsets.all(10),
                    child: CupertinoActivityIndicator(),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

Widget secretField(
  BuildContext context,
  TextEditingController controller,
  String label, {
  bool obscure = true,
  bool numeric = false,
  VoidCallback? onSubmitted,
}) {
  final p = Palette(context);
  return Semantics(
    label: label,
    child: CupertinoTextField(
      controller: controller,
      placeholder: label,
      placeholderStyle: TextStyle(color: p.secondary),
      onSubmitted: onSubmitted == null ? null : (_) => onSubmitted(),
      obscureText: obscure,
      keyboardType: numeric ? TextInputType.number : null,
      inputFormatters: numeric
          ? [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(appPinLength),
            ]
          : null,
      enableSuggestions: false,
      autocorrect: false,
      enableIMEPersonalizedLearning: false,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: p.separator),
      ),
    ),
  );
}

void validatePassword(String password, String confirmation) {
  if (password.runes.length < 16)
    throw const VaultException(
      'Choose at least 16 characters for your passphrase.',
    );
  if (password != confirmation)
    throw const VaultException('The two passphrases do not match.');
}

class Settings extends StatefulWidget {
  const Settings({super.key, required this.driver, this.openAutoImport});
  final VoidCallback? openAutoImport;
  final VaultDriver driver;
  @override
  State<Settings> createState() => _SettingsState();
}

class _SettingsState extends State<Settings> {
  String? _error;
  bool _busy = false;
  VaultDriver get driver => widget.driver;

  Future<void> run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } on VaultException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: driver,
    builder: (context, _) {
      final p = Palette(context);
      return ColoredBox(
        color: p.canvas,
        child: SafeArea(
          bottom: false,
          child: ReadableWidth(
            maxWidth: 1020,
            child: ListView(
              key: const Key('settings-scroll'),
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 30),
              children: [
                Semantics(
                  header: true,
                  child: Text(
                    'Settings',
                    style: TextStyle(
                      fontSize: 40,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -1.6,
                      color: p.label,
                    ),
                  ),
                ),
                const SizedBox(height: 23),
                if (_error case final message?) ErrorText(message),
                if (_busy)
                  Semantics(
                    label: 'Updating settings',
                    liveRegion: true,
                    child: const CupertinoActivityIndicator(),
                  ),
                AdaptiveColumns(
                  first: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _SettingsGroup(
                        title: 'Appearance',
                        children: [
                          for (final mode in Appearance.values)
                            Semantics(
                              selected: mode == driver.appearance,
                              child: VaultRow(
                                leading: IconTile(
                                  switch (mode) {
                                    Appearance.system =>
                                      CupertinoIcons.device_phone_portrait,
                                    Appearance.light => CupertinoIcons.sun_max,
                                    Appearance.dark => CupertinoIcons.moon,
                                  },
                                  TileTone.violet,
                                  size: 32,
                                ),
                                title: switch (mode) {
                                  Appearance.system => 'System',
                                  Appearance.light => 'Light',
                                  Appearance.dark => 'Dark',
                                },
                                onTap: () =>
                                    run(() => driver.setAppearance(mode)),
                                trailing: mode == driver.appearance
                                    ? Icon(
                                        CupertinoIcons.check_mark,
                                        color: p.blue,
                                        size: 18,
                                      )
                                    : const SizedBox(width: 18),
                              ),
                            ),
                        ],
                      ),
                      if (widget.openAutoImport != null)
                        _SettingsGroup(
                          title: 'Imports',
                          children: [
                            VaultRow(
                              title: 'Auto Import',
                              subtitle: 'Watched folders and automatic uploads',
                              leading: const IconTile(
                                CupertinoIcons.cloud_upload,
                                TileTone.blue,
                                size: 32,
                              ),
                              onTap: widget.openAutoImport,
                            ),
                          ],
                        ),
                      _SettingsGroup(
                        title: 'Vault Security',
                        children: [
                          VaultRow(
                            title: 'Change Vault Password',
                            leading: const IconTile(
                              CupertinoIcons.lock,
                              TileTone.orange,
                              size: 32,
                            ),
                            onTap: () => Navigator.of(context).push(
                              CupertinoPageRoute<void>(
                                settings: VaultScreen(ChangePassword.new),
                                builder: (_) => ChangePassword(driver),
                              ),
                            ),
                          ),
                          VaultRow(
                            title: 'Recovery Key',
                            leading: const IconTile(
                              CupertinoIcons.lock_shield,
                              TileTone.orange,
                              size: 32,
                            ),
                            subtitle: 'Generate a replacement recovery key',
                            onTap: () => Navigator.of(context).push(
                              CupertinoPageRoute<void>(
                                settings: VaultScreen(_RecoveryKeyPage.new),
                                builder: (_) => _RecoveryKeyPage(driver),
                              ),
                            ),
                          ),
                          VaultRow(
                            title: 'Recovery Guidance',
                            leading: const IconTile(
                              CupertinoIcons.info_circle,
                              TileTone.orange,
                              size: 32,
                            ),
                            onTap: () => showCupertinoDialog<void>(
                              context: context,
                              builder: (context) => CupertinoAlertDialog(
                                title: const Text(
                                  'Recovery and backup passkeys',
                                ),
                                content: const Text(
                                  'Use an account password or passkey to sign in. A recovery key helps unlock your vault after sign-in when you forget your passphrase. Keep the recovery key somewhere safe and add a backup passkey for account access. If you lose the passphrase, recovery key, and all unlocked devices, your vault cannot be recovered.',
                                ),
                                actions: [
                                  CupertinoDialogAction(
                                    onPressed: () => Navigator.pop(context),
                                    child: const Text('Done'),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                  second: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (driver.supportsDeviceUnlock ||
                          driver.supportsAppPin ||
                          driver.supportsScreenshotSetting)
                        _SettingsGroup(
                          title: 'Device Privacy',
                          children: [
                            if (driver.supportsAppPin)
                              VaultRow(
                                title: 'App PIN',
                                subtitle: driver.appPinEnabled
                                    ? 'Change or remove the PIN on this device'
                                    : 'Set a PIN to unlock Kagaz on this device',
                                leading: const IconTile(
                                  CupertinoIcons.lock,
                                  TileTone.green,
                                  size: 32,
                                ),
                                onTap: () => Navigator.of(context).push(
                                  CupertinoPageRoute<void>(
                                    builder: (_) => _AppPinSettings(driver),
                                  ),
                                ),
                              ),
                            if (driver.supportsDeviceUnlock) ...[
                              MergeSemantics(
                                child: VaultRow(
                                  title: 'Biometric Unlock',
                                  leading: const IconTile(
                                    CupertinoIcons.person_crop_circle,
                                    TileTone.green,
                                    size: 32,
                                  ),
                                  subtitle: driver.biometricsAvailable
                                      ? null
                                      : 'Unavailable on this device',
                                  trailing: CupertinoSwitch(
                                    value: driver.biometricEnabled,
                                    onChanged:
                                        _busy || !driver.biometricsAvailable
                                        ? null
                                        : (value) => run(
                                            () => driver.setBiometric(value),
                                          ),
                                  ),
                                ),
                              ),
                              MergeSemantics(
                                child: VaultRow(
                                  title: 'Device Screen Lock',
                                  leading: const IconTile(
                                    CupertinoIcons.device_phone_portrait,
                                    TileTone.green,
                                    size: 32,
                                  ),
                                  subtitle: driver.screenLockAvailable
                                      ? 'Use your device PIN, pattern, password, or passcode'
                                      : 'Set a screen lock on this device to enable',
                                  trailing: CupertinoSwitch(
                                    value: driver.screenLockEnabled,
                                    onChanged:
                                        _busy ||
                                            (!driver.screenLockAvailable &&
                                                !driver.screenLockEnabled)
                                        ? null
                                        : (value) => run(
                                            () => driver.setScreenLock(value),
                                          ),
                                  ),
                                ),
                              ),
                            ],
                            if (driver.supportsScreenshotSetting)
                              MergeSemantics(
                                child: VaultRow(
                                  title: 'Allow Screenshots',
                                  leading: const IconTile(
                                    CupertinoIcons.camera,
                                    TileTone.green,
                                    size: 32,
                                  ),
                                  subtitle: 'Allow screen capture while Kagaz is open on this device',
                                  trailing: CupertinoSwitch(
                                    value: driver.screenshotsAllowed,
                                    onChanged: _busy
                                        ? null
                                        : (value) => run(
                                            () => driver.setScreenshotsAllowed(
                                              value,
                                            ),
                                          ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      _SettingsGroup(
                        title: 'Account',
                        children: [
                          VaultRow(
                            title: 'Share Invite Link',
                            leading: const IconTile(
                              CupertinoIcons.share,
                              TileTone.blue,
                              size: 32,
                            ),
                            subtitle:
                                'Invite someone to create a Kagaz account',
                            onTap: () => Navigator.of(context).push(
                              CupertinoPageRoute<void>(
                                settings: VaultScreen(_InvitePage.new),
                                builder: (_) => _InvitePage(driver),
                              ),
                            ),
                          ),
                          if (driver.supportsPasskeys)
                            VaultRow(
                              title: 'Manage Passkeys',
                              leading: const IconTile(
                                CupertinoIcons.person_crop_circle,
                                TileTone.blue,
                                size: 32,
                              ),
                              onTap: () => Navigator.of(context).push(
                                CupertinoPageRoute<void>(
                                  settings: VaultScreen(PasskeysPage.new),
                                  builder: (_) => PasskeysPage(driver),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
                Group(
                  children: [
                    SizedBox(
                      width: double.infinity,
                      child: CupertinoButton(
                        minimumSize: const Size.square(44),
                        onPressed: _busy ? null : () => run(driver.signOut),
                        child: Text(
                          'Sign Out',
                          style: TextStyle(
                            color: _busy ? p.secondary : p.danger,
                            fontWeight: FontWeight.w600,
                          ),
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

class _SettingsGroup extends StatelessWidget {
  const _SettingsGroup({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 20),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.only(start: 14, bottom: 8),
          child: SectionTitle(title),
        ),
        Group(children: children, indent: 59),
      ],
    ),
  );
}

class _RecoveryKeyCard extends StatefulWidget {
  const _RecoveryKeyCard({
    required this.keyText,
    required this.saved,
    this.onSaved,
    this.copyEnabled = true,
  });

  final String keyText;
  final bool saved;
  final ValueChanged<bool>? onSaved;
  final bool copyEnabled;

  @override
  State<_RecoveryKeyCard> createState() => _RecoveryKeyCardState();
}

class _RecoveryKeyCardState extends State<_RecoveryKeyCard> {
  String? _copyStatus;

  Future<void> _copy() async {
    String? status;
    try {
      if (!await DeviceServices.copyDocumentValue(widget.keyText)) {
        status = 'Recovery key copied';
      }
    } on Exception {
      status = 'Could not copy the recovery key';
    }
    if (mounted) setState(() => _copyStatus = status);
  }

  @override
  Widget build(BuildContext context) => Group(
    children: [
      Padding(
        padding: const EdgeInsets.all(16),
        child: Text(
          widget.keyText,
          style: const TextStyle(
            fontFamily: 'monospace',
            fontSize: 17,
            height: 1.5,
          ),
        ),
      ),
      CupertinoButton(
        onPressed: widget.copyEnabled ? _copy : null,
        child: const Text('Copy Recovery Key'),
      ),
      if (_copyStatus case final status?)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Semantics(liveRegion: true, child: Text(status)),
        ),
      VaultRow(
        title: 'I saved my recovery key',
        trailing: CupertinoSwitch(
          value: widget.saved,
          onChanged: widget.onSaved,
        ),
      ),
    ],
  );
}

class _RecoveryKeyPage extends StatefulWidget {
  const _RecoveryKeyPage(this.driver);

  final VaultDriver driver;

  @override
  State<_RecoveryKeyPage> createState() => _RecoveryKeyPageState();
}

class _RecoveryKeyPageState extends State<_RecoveryKeyPage> {
  String? _key, _error;
  bool _busy = false, _saved = false, _activated = false;

  @override
  void dispose() {
    widget.driver.discardRecoveryRotation();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } on VaultException catch (error) {
      if (mounted) {
        setState(() {
          _error = error.message;
          if (error.code == 'revision_conflict') {
            _key = null;
            _saved = false;
          }
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: CupertinoPageScaffold(
      navigationBar: const CupertinoNavigationBar(middle: Text('Recovery Key')),
      child: SafeArea(
        child: ReadableWidth(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text(
                _activated
                    ? 'Your new recovery key is active. Keep it somewhere safe.'
                    : 'If you lost your recovery key, generate a new one while the vault is unlocked. Save the new key before activating it. Activation replaces the previous key.',
              ),
              const SizedBox(height: 16),
              if (_error case final error?) ErrorText(error),
              if (_busy) const CupertinoActivityIndicator(),
              if (_key case final key?)
                _RecoveryKeyCard(
                  keyText: key,
                  saved: _saved,
                  copyEnabled: !_busy,
                  onSaved: _busy || _activated
                      ? null
                      : (value) => setState(() => _saved = value),
                ),
              const SizedBox(height: 12),
              if (_activated)
                CupertinoButton.filled(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Done'),
                )
              else if (_key == null)
                CupertinoButton.filled(
                  onPressed: _busy
                      ? null
                      : () => _run(() async {
                          final key = await widget.driver
                              .prepareRecoveryRotation();
                          if (mounted) setState(() => _key = key);
                        }),
                  child: const Text('Generate Recovery Key'),
                )
              else
                CupertinoButton.filled(
                  onPressed: !_saved || _busy
                      ? null
                      : () => _run(() async {
                          await widget.driver.confirmRecoveryRotation(
                            requestAccountPassword: () =>
                                _promptAccountPassword(context),
                          );
                          if (mounted) setState(() => _activated = true);
                        }),
                  child: const Text('Activate New Key'),
                ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _InvitePage extends StatefulWidget {
  const _InvitePage(this.driver);

  final VaultDriver driver;

  @override
  State<_InvitePage> createState() => _InvitePageState();
}

class _InvitePageState extends State<_InvitePage> {
  Uri? _link;
  String? _error, _status;
  bool _busy = false;

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = _status = null;
    });
    try {
      await action();
    } on VaultException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } on Exception {
      if (mounted)
        setState(
          () => _error = 'The invite link could not be shared or copied.',
        );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final link = _link;
    return CupertinoPageScaffold(
      navigationBar: const CupertinoNavigationBar(
        middle: Text('Share Invite Link'),
      ),
      child: SafeArea(
        child: ReadableWidth(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              const Text(
                'An invite link allows one person to create a separate Kagaz account. It expires after 24 hours.',
              ),
              if (_error case final error?) ErrorText(error),
              if (_status case final status?)
                Semantics(liveRegion: true, child: Text(status)),
              if (_busy) const CupertinoActivityIndicator(),
              if (link == null)
                CupertinoButton.filled(
                  onPressed: _busy
                      ? null
                      : () => _run(() async {
                          final created = await widget.driver.createInvite(
                            requestAccountPassword: () =>
                                _promptAccountPassword(context),
                          );
                          if (mounted) setState(() => _link = created);
                        }),
                  child: const Text('Create Invite Link'),
                )
              else ...[
                const SizedBox(height: 16),
                if (widget.driver.supportsShareSheet)
                  Builder(
                    builder: (context) => CupertinoButton.filled(
                      onPressed: _busy
                          ? null
                          : () => _run(() async {
                              final box =
                                  context.findRenderObject() as RenderBox;
                              await widget.driver.shareInvite(
                                link,
                                origin:
                                    box.localToGlobal(Offset.zero) & box.size,
                              );
                            }),
                      child: const Text('Share Link'),
                    ),
                  ),
                CupertinoButton(
                  onPressed: _busy
                      ? null
                      : () => _run(() async {
                          final confirmed =
                              await DeviceServices.copyDocumentValue(
                                link.toString(),
                              );
                          if (mounted && !confirmed)
                            setState(() => _status = 'Invite link copied');
                        }),
                  child: const Text('Copy Link'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

Future<String?> _promptAccountPassword(BuildContext context) =>
    showCupertinoDialog<String>(
      context: context,
      builder: (_) => const _AccountPasswordDialog(),
    );

class _AccountPasswordDialog extends StatefulWidget {
  const _AccountPasswordDialog();

  @override
  State<_AccountPasswordDialog> createState() => _AccountPasswordDialogState();
}

class _AccountPasswordDialogState extends State<_AccountPasswordDialog> {
  final _password = TextEditingController();

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CupertinoAlertDialog(
    title: const Text('Verify Your Account'),
    content: Padding(
      padding: const EdgeInsets.only(top: 12),
      child: secretField(context, _password, 'Account password'),
    ),
    actions: [
      CupertinoDialogAction(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      CupertinoDialogAction(
        onPressed: () {
          if (_password.text.isNotEmpty) Navigator.pop(context, _password.text);
        },
        child: const Text('Verify'),
      ),
    ],
  );
}

class _AppPinSettings extends StatefulWidget {
  const _AppPinSettings(this.driver);
  final VaultDriver driver;

  @override
  State<_AppPinSettings> createState() => _AppPinSettingsState();
}

class _AppPinSettingsState extends State<_AppPinSettings> {
  final _passphrase = TextEditingController();
  final _pin = TextEditingController();
  final _confirmation = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _passphrase.dispose();
    _pin.dispose();
    _confirmation.dispose();
    super.dispose();
  }

  Future<void> _save({bool remove = false}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (remove) {
        await widget.driver.setAppPin(null);
      } else {
        final pin = _pin.text;
        if (pin != _confirmation.text) {
          throw const VaultException('The two PINs do not match.');
        }
        await widget.driver.setAppPin(pin, passphrase: _passphrase.text);
      }
      if (mounted) Navigator.pop(context);
    } on VaultException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette(context);
    final enabled = widget.driver.appPinEnabled;
    return CupertinoPageScaffold(
      backgroundColor: p.canvas,
      navigationBar: CupertinoNavigationBar(
        middle: Text(enabled ? 'Change App PIN' : 'Set App PIN'),
      ),
      child: SafeArea(
        child: ReadableWidth(
          child: ListView(
            padding: const EdgeInsets.all(16),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            children: [
              Text(
                'Choose 6 to 12 digits to unlock Kagaz on this device.',
                style: TextStyle(color: p.secondary, fontSize: 15),
              ),
              const SizedBox(height: 16),
              secretField(context, _passphrase, 'Current vault passphrase'),
              const SizedBox(height: 10),
              secretField(context, _pin, 'New App PIN', numeric: true),
              const SizedBox(height: 10),
              secretField(
                context, _confirmation, 'Confirm App PIN', numeric: true,
                onSubmitted: _busy ? null : _save,
              ),
              const SizedBox(height: 13),
              if (_error case final error?) ErrorText(error),
              CupertinoButton.filled(
                onPressed: _busy ? null : _save,
                child: const Text('Save PIN'),
              ),
              if (enabled)
                CupertinoButton(
                  onPressed: _busy ? null : () => _save(remove: true),
                  child: Text('Remove PIN', style: TextStyle(color: p.danger)),
                ),
              if (_busy)
                const Padding(
                  padding: EdgeInsets.all(12),
                  child: CupertinoActivityIndicator(),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class ChangePassword extends StatefulWidget {
  const ChangePassword(this.driver, {super.key, this.recovery = false});
  final VaultDriver driver;
  final bool recovery;
  @override
  State<ChangePassword> createState() => _ChangePasswordState();
}

class _ChangePasswordState extends State<ChangePassword> {
  final _current = TextEditingController(),
      _next = TextEditingController(),
      _confirm = TextEditingController();
  bool _busy = false, _unlockedDevice = false;
  String? _error;
  @override
  void dispose() {
    _current.dispose();
    _next.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> submit() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      validatePassword(_next.text, _confirm.text);
      await widget.driver.replacePassword(
        _next.text,
        oldPassword: widget.recovery || _unlockedDevice ? null : _current.text,
        recovery: widget.recovery ? _current.text : null,
        requestAccountPassword: () => _promptAccountPassword(context),
      );
      if (!mounted) return;
      // A recovery route is removed when the session switches from locked to open.
      await showCupertinoDialog<void>(
        context: context,
        builder: (context) => CupertinoAlertDialog(
          title: const Text('Vault password updated'),
          content: const Text(
            'Use the new passphrase the next time you unlock your vault.',
          ),
          actions: [
            CupertinoDialogAction(
              onPressed: () => Navigator.pop(context),
              child: const Text('Done'),
            ),
          ],
        ),
      );
      if (mounted) Navigator.pop(context);
    } on VaultException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette(context);
    return CupertinoPageScaffold(
      backgroundColor: p.canvas,
      navigationBar: CupertinoNavigationBar(
        middle: Text(
          widget.recovery ? 'Recover Vault' : 'Change Vault Password',
        ),
      ),
      child: SafeArea(
        child: ReadableWidth(
          child: ListView(
            padding: const EdgeInsets.all(16),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            children: [
              Text(
                widget.recovery
                    ? 'Enter your saved recovery key, then verify your account.'
                    : 'Changing the passphrase protects the latest password envelope. Previously unlocked devices and copies of an old envelope may still have access.',
                style: TextStyle(color: p.secondary, fontSize: 15),
              ),
              const SizedBox(height: 16),
              if (!_unlockedDevice)
                secretField(
                  context,
                  _current,
                  widget.recovery ? 'Recovery key' : 'Current vault passphrase',
                  obscure: !widget.recovery,
                ),
              if (!widget.recovery)
                CupertinoButton(
                  onPressed: _busy
                      ? null
                      : () => setState(() {
                          _unlockedDevice = !_unlockedDevice;
                          _current.clear();
                        }),
                  child: Text(
                    _unlockedDevice
                        ? 'Use current passphrase'
                        : 'Forgot passphrase? Use this unlocked device',
                  ),
                ),
              const SizedBox(height: 10),
              secretField(context, _next, 'New vault passphrase'),
              const SizedBox(height: 9),
              secretField(context, _confirm, 'Confirm new passphrase'),
              const SizedBox(height: 13),
              if (_error case final message?) ErrorText(message),
              CupertinoButton.filled(
                onPressed: _busy ? null : submit,
                child: const Text('Verify Account and Save'),
              ),
              if (_busy)
                const Padding(
                  padding: EdgeInsets.all(12),
                  child: CupertinoActivityIndicator(),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class PasskeysPage extends StatefulWidget {
  const PasskeysPage(this.driver, {super.key});
  final VaultDriver driver;
  @override
  State<PasskeysPage> createState() => _PasskeysPageState();
}

class _PasskeysPageState extends State<PasskeysPage> {
  List<PasskeyInfo> _keys = [];
  bool _busy = false;
  String? _error;
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load([Future<void> Function()? operation]) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (operation != null) await operation();
      final keys = await widget.driver.passkeys();
      if (mounted) setState(() => _keys = keys);
    } on VaultException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette(context);
    return CupertinoPageScaffold(
      backgroundColor: p.canvas,
      navigationBar: const CupertinoNavigationBar(
        middle: Text('Manage Passkeys'),
      ),
      child: SafeArea(
        child: ReadableWidth(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text(
                'A passkey offers another way to sign in and verifies sensitive account changes. You need your vault passphrase or recovery key to decrypt your documents.',
                style: TextStyle(color: p.secondary, fontSize: 15),
              ),
              const SizedBox(height: 16),
              if (_error case final error?) ErrorText(error),
              if (_busy) const CupertinoActivityIndicator(),
              Group(
                children: [
                  for (var i = 0; i < _keys.length; i++)
                    VaultRow(
                      title: 'Passkey ${i + 1}',
                      subtitle:
                          'Added ${_keys[i].createdAt.toLocal().toIso8601String().split('T').first}',
                      trailing: _keys.length < 2
                          ? null
                          : CupertinoButton(
                              onPressed: _busy
                                  ? null
                                  : () async {
                                      final key = _keys[i];
                                      if (await confirm(
                                            context,
                                            'Remove this passkey?',
                                            'You can no longer use this credential to sign in.',
                                            'Remove',
                                          ) &&
                                          mounted) {
                                        await load(
                                          () => widget.driver.removePasskey(
                                            key.id,
                                          ),
                                        );
                                      }
                                    },
                              child: Text(
                                'Remove',
                                style: TextStyle(color: p.danger),
                              ),
                            ),
                    ),
                  CupertinoButton(
                    onPressed: _busy
                        ? null
                        : () => load(
                            () => widget.driver.addPasskey(
                              requestAccountPassword: () =>
                                  _promptAccountPassword(context),
                            ),
                          ),
                    child: Text(
                      _keys.isEmpty ? 'Add Passkey' : 'Add Backup Passkey',
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
