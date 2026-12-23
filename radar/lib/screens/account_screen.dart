import '../l10n/app_copy.dart';

import 'package:material_ui/material_ui.dart';
import '../data/api/api_client.dart';
import '../data/api/http_repository.dart';
import '../data/repository.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_tabler_icons/flutter_tabler_icons.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:sign_in_with_apple/sign_in_with_apple.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show AuthException;
import '../services/supabase_bridge.dart';
import '../state/app_state.dart';
import '../theme/tokens.dart';
import '../widgets/primitives.dart';
import 'onboarding/topics_screen.dart';
import 'root_shell.dart';
import '../services/legal_links.dart';
import '../services/platform_services.dart';
import '../widgets/delete_account_button.dart';
import '../widgets/sign_out_button.dart';

enum _Mode { login, register, forgot, reset }

class AccountScreen extends StatefulWidget {
  const AccountScreen({super.key, this.resetToken, this.register = false});
  final bool register;
  final String? resetToken;
  @override
  State<AccountScreen> createState() => _AccountScreenState();
}

class _AccountScreenState extends State<AccountScreen> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _confirmPassword = TextEditingController();
  late _Mode _mode;
  bool _busy = false;
  bool _visible = false;
  String? _error;
  String? _message;
  ApiClient? get _api => AppScope.read(context).repo is HttpRepository
      ? (AppScope.read(context).repo as HttpRepository).api
      : null;
  @override
  void initState() {
    super.initState();
    _mode = widget.resetToken != null
        ? _Mode.reset
        : widget.register
            ? _Mode.register
            : _Mode.login;
  }

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _password.dispose();
    _confirmPassword.dispose();
    super.dispose();
  }

  void _change(_Mode mode) {
    if (_busy) return;
    setState(() {
      _mode = mode;
      _error = null;
      _message = null;
      _password.clear();
      _confirmPassword.clear();
      _form.currentState?.reset();
    });
  }

  Future<void> _run(Future<void> Function() task) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _message = null;
    });
    try {
      await task();
    } on GoogleSignInException catch (e) {
      if (mounted) {
        setState(() => e.code == GoogleSignInExceptionCode.canceled
            ? _message =
                'O login com o Google não foi concluído. Toque de novo para entrar pelo navegador.'
            : _error = 'Não foi possível entrar com Google. Tente novamente.');
      }
    } on SignInWithAppleAuthorizationException catch (e) {
      if (mounted && e.code != AuthorizationErrorCode.canceled) {
        setState(() =>
            _error = 'Não foi possível entrar com a Apple. Tente novamente.');
      }
    } on AuthException catch (e) {
      if (mounted && e.code != 'flow_state_not_found') {
        setState(() =>
            _error = 'Não foi possível autenticar sua conta. Tente novamente.');
      }
    } on RepoException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } on Object {
      if (mounted) {
        setState(() => _error = 'Não foi possível concluir. Tente novamente.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _finishAccount() async {
    final state = AppScope.read(context);
    await state.reloadIdentity();
    if (!mounted) return;
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute<void>(
          builder: (_) =>
              state.onboarded ? const RootShell() : const TopicsScreen()),
      (_) => false,
    );
  }

  void _requireApi() {
    if (_api == null) {
      throw const RepoException(
          'O acesso à conta está indisponível nesta versão. Conecte o aplicativo ao servidor e tente novamente.');
    }
  }

  Future<void> _submit() async {
    if (!(_form.currentState?.validate() ?? false)) return;
    await _run(() async {
      _requireApi();
      switch (_mode) {
        case _Mode.login:
          await _api!.signIn(_email.text, _password.text);
          _password.clear();
          await _finishAccount();
        case _Mode.register:
          await _api!.signUp(_name.text, _email.text, _password.text);
          _password.clear();
          await _finishAccount();
        case _Mode.forgot:
          await _api!.forgotPassword(_email.text);
          if (mounted) {
            setState(() => _message =
                'Se esse email tiver uma conta, você receberá um link para criar outra senha.');
          }
        case _Mode.reset:
          await _api!.resetPassword(widget.resetToken!, _password.text);
          _password.clear();
          if (mounted) {
            setState(() {
              _mode = _Mode.login;
              _message = 'Senha alterada. Entre com sua nova senha.';
            });
          }
      }
    });
  }

  /// "Continuar com Apple" aparece ao lado do Google (App Store, regra 4.8).
  /// No iPhone usa a folha nativa; na web e no Android, o fluxo do Supabase.
  /// Desligado até o Sign In with Apple estar configurado na Apple e no
  /// Supabase: ligue com --dart-define=ENABLE_APPLE_SIGN_IN=true.
  bool get _offersApple =>
      SupabaseBridge.appleEnabled &&
      (kIsWeb ||
          defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.android);

  Future<void> _social(bool apple) => _run(() async {
        _requireApi();
        if (!SupabaseBridge.ready) {
          throw const RepoException(
              'O login social ainda não está disponível nesta versão. Use email e senha.');
        }
        final token = await SupabaseBridge.socialToken(apple: apple);
        await _api!.socialSignIn(token);
        await _finishAccount();
      });
  Future<void> _link(bool apple) => _run(() async {
        _requireApi();
        if (!SupabaseBridge.ready) {
          throw const RepoException(
              'O login social ainda não está disponível nesta versão. Use email e senha.');
        }
        final token = await SupabaseBridge.socialToken(apple: apple);
        await _api!.linkSocial(token);
        if (mounted) setState(() => _message = 'Acesso vinculado à sua conta.');
      });
  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final account = state.isAccount &&
        !(_api?.sessionExpired ?? false) &&
        widget.resetToken == null;
    if (account) return _accountView(context, state);
    final title = switch (_mode) {
      _Mode.login => 'Entrar no NewsHertz',
      _Mode.register => 'Criar sua conta',
      _Mode.forgot => 'Recuperar senha',
      _Mode.reset => 'Criar nova senha'
    };
    final subtitle = switch (_mode) {
      _Mode.login =>
        'Bom te ver de novo. Suas notícias continuam de onde você parou.',
      _Mode.register =>
        'Crie sua conta para escolher seus interesses e montar seu feed.',
      _Mode.forgot =>
        'Informe o email da sua conta. Enviamos um link para você criar uma nova senha.',
      _Mode.reset => 'Escolha uma nova senha com pelo menos 8 caracteres.',
    };
    final social = _mode == _Mode.login || _mode == _Mode.register;
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          scrolledUnderElevation: 0),
      body: Stack(
        children: [
          const Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: 420,
              child: RadialGlow(
                  alignment: Alignment(-0.7, -1), opacity: 0.16, radius: 1.1)),
          SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480),
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(24, 8, 24, 32),
                  children: [
                    const Align(
                        alignment: Alignment.centerLeft,
                        child: ExcludeSemantics(child: AppIcon(size: 52))),
                    const SizedBox(height: 24),
                    Semantics(
                        header: true,
                        child:
                            Text(context.tr(title), style: RText.largeTitle)),
                    const SizedBox(height: 8),
                    Text(context.tr(subtitle),
                        style: RText.callout.withColor(RColors.textSecondary)),
                    const SizedBox(height: 28),
                    if (social) ...[
                      if (_offersApple) ...[
                        _AppleButton(
                            onPressed: _busy ? null : () => _social(true)),
                        const SizedBox(height: 10),
                      ],
                      _SocialButton(
                          label: 'Continuar com Google',
                          icon: TablerIcons.brand_google,
                          onPressed: _busy ? null : () => _social(false)),
                      const SizedBox(height: 24),
                      _OrDivider(label: context.tr('ou com seu email')),
                      const SizedBox(height: 24),
                    ],
                    _formFields(context),
                    if (_error != null) ...[
                      const SizedBox(height: 16),
                      _Notice(text: _error!, error: true),
                    ],
                    if (_message != null) ...[
                      const SizedBox(height: 16),
                      _Notice(text: _message!),
                    ],
                    const SizedBox(height: 20),
                    RButton(
                        _busy
                            ? 'Aguarde…'
                            : switch (_mode) {
                                _Mode.login => 'Entrar',
                                _Mode.register => 'Criar conta',
                                _Mode.forgot => 'Enviar link',
                                _Mode.reset => 'Salvar nova senha'
                              },
                        onPressed: _busy ? null : _submit),
                    const SizedBox(height: 20),
                    _switchRow(context),
                    if (social) ...[
                      const SizedBox(height: 28),
                      const _LegalNotice(),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Conta já conectada: nome, email, vincular acessos, sair e excluir.
  Widget _accountView(BuildContext context, AppState state) => Scaffold(
        appBar: AppBar(title: Text(context.tr('Sua conta'))),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: ListView(
                padding: const EdgeInsets.all(24),
                children: [
                  Text(state.userName, style: RText.title2),
                  if (state.userEmail != null) ...[
                    const SizedBox(height: 8),
                    Text(state.userEmail!,
                        style: RText.body.withColor(RColors.textSecondary))
                  ],
                  const SizedBox(height: 24),
                  if (SupabaseBridge.ready) ...[
                    _SocialButton(
                        label: 'Vincular Google',
                        icon: TablerIcons.brand_google,
                        onPressed: _busy ? null : () => _link(false)),
                    if (_offersApple) ...[
                      const SizedBox(height: 10),
                      _SocialButton(
                          label: 'Vincular Apple',
                          icon: TablerIcons.brand_apple,
                          onPressed: _busy ? null : () => _link(true)),
                    ],
                    const SizedBox(height: 16),
                  ],
                  const SignOutButton(),
                  const SizedBox(height: 12),
                  const DeleteAccountButton(),
                  if (_error != null) ...[
                    const SizedBox(height: 16),
                    _Notice(text: _error!, error: true),
                  ],
                  if (_message != null) ...[
                    const SizedBox(height: 16),
                    _Notice(text: _message!),
                  ],
                ],
              ),
            ),
          ),
        ),
      );

  Widget _formFields(BuildContext context) {
    final newPassword = _mode == _Mode.register || _mode == _Mode.reset;
    return Form(
      key: _form,
      child: AutofillGroup(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_mode == _Mode.register) ...[
              const _FieldLabel('Nome'),
              TextFormField(
                  controller: _name,
                  decoration: _decoration(
                      context, 'Como quer ser chamado', TablerIcons.user),
                  textCapitalization: TextCapitalization.words,
                  textInputAction: TextInputAction.next,
                  autofillHints: const [AutofillHints.name],
                  maxLength: 80,
                  enabled: !_busy,
                  validator: (value) => (value?.trim().isEmpty ?? true)
                      ? context.tr('Informe seu nome.')
                      : null),
              const SizedBox(height: 16),
            ],
            if (_mode != _Mode.reset) ...[
              const _FieldLabel('Email'),
              TextFormField(
                  controller: _email,
                  decoration:
                      _decoration(context, 'voce@email.com', TablerIcons.mail),
                  keyboardType: TextInputType.emailAddress,
                  textInputAction: _mode == _Mode.forgot
                      ? TextInputAction.done
                      : TextInputAction.next,
                  autofillHints: const [AutofillHints.email],
                  autocorrect: false,
                  maxLength: 254,
                  enabled: !_busy,
                  validator: (value) => value != null &&
                          RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$')
                              .hasMatch(value.trim())
                      ? null
                      : context.tr('Informe um email válido.'),
                  onFieldSubmitted:
                      _mode == _Mode.forgot ? (_) => _submit() : null),
              const SizedBox(height: 16),
            ],
            if (_mode != _Mode.forgot) ...[
              Row(children: [
                const Expanded(child: _FieldLabel('Senha')),
                if (_mode == _Mode.login)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: _TextLink('Esqueci minha senha',
                        onTap: _busy ? null : () => _change(_Mode.forgot)),
                  ),
              ]),
              TextFormField(
                  controller: _password,
                  decoration: _decoration(
                      context,
                      newPassword ? 'Pelo menos 8 caracteres' : 'Sua senha',
                      TablerIcons.lock,
                      suffix: IconButton(
                          tooltip: context
                              .tr(_visible ? 'Ocultar senha' : 'Mostrar senha'),
                          onPressed: () => setState(() => _visible = !_visible),
                          icon: Icon(
                              _visible ? TablerIcons.eye_off : TablerIcons.eye,
                              size: 20,
                              color: RColors.textSecondary))),
                  obscureText: !_visible,
                  enableSuggestions: false,
                  autocorrect: false,
                  textInputAction:
                      newPassword ? TextInputAction.next : TextInputAction.done,
                  autofillHints: [
                    _mode == _Mode.login
                        ? AutofillHints.password
                        : AutofillHints.newPassword
                  ],
                  enabled: !_busy,
                  validator: (value) => value == null || value.isEmpty
                      ? context.tr('Informe sua senha.')
                      : _mode != _Mode.login && value.length < 8
                          ? context.tr('Use pelo menos 8 caracteres.')
                          : null,
                  onFieldSubmitted: newPassword ? null : (_) => _submit()),
            ],
            if (newPassword) ...[
              const SizedBox(height: 16),
              const _FieldLabel('Confirmar senha'),
              TextFormField(
                controller: _confirmPassword,
                decoration:
                    _decoration(context, 'Repita a senha', TablerIcons.lock),
                obscureText: !_visible,
                enableSuggestions: false,
                autocorrect: false,
                textInputAction: TextInputAction.done,
                enabled: !_busy,
                validator: (value) => value == _password.text
                    ? null
                    : context.tr('As senhas precisam ser iguais.'),
                onFieldSubmitted: (_) => _submit(),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// Rodapé que alterna entre entrar, criar conta e recuperar a senha.
  Widget _switchRow(BuildContext context) {
    final (String? question, String? link, _Mode? target) = switch (_mode) {
      _Mode.login => ('Ainda não tem conta?', 'Criar conta', _Mode.register),
      _Mode.register => ('Já tem conta?', 'Entrar', _Mode.login),
      _Mode.forgot => (null, 'Voltar para entrar', _Mode.login),
      _Mode.reset => (null, null, null),
    };
    if (link == null || target == null) return const SizedBox.shrink();
    return Wrap(
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 6,
      children: [
        if (question != null)
          Text(context.tr(question),
              style: RText.subheadline.withColor(RColors.textSecondary)),
        _TextLink(link,
            onTap: _busy ? null : () => _change(target), emphasized: true),
      ],
    );
  }
}

/// Campo do formulário: fundo de cartão, cantos arredondados e foco em verde.
InputDecoration _decoration(BuildContext context, String hint, IconData icon,
    {Widget? suffix}) {
  OutlineInputBorder border(Color color, [double width = 1]) =>
      OutlineInputBorder(
          borderRadius: BorderRadius.circular(RRadius.field),
          borderSide: BorderSide(color: color, width: width));
  return InputDecoration(
    hintText: context.tr(hint),
    hintStyle: RText.body.withColor(RColors.textTertiary),
    prefixIcon: Icon(icon, size: 20, color: RColors.textSecondary),
    suffixIcon: suffix,
    filled: true,
    fillColor: RColors.bgCard,
    counterText: '',
    isDense: true,
    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 17),
    border: border(Colors.white.withValues(alpha: 0.08)),
    enabledBorder: border(Colors.white.withValues(alpha: 0.08)),
    disabledBorder: border(Colors.white.withValues(alpha: 0.04)),
    focusedBorder: border(RColors.radar, 1.5),
    errorBorder: border(RColors.urgent.withValues(alpha: 0.7)),
    focusedErrorBorder: border(RColors.urgent, 1.5),
    errorStyle: RText.footnote.withColor(RColors.urgent),
  );
}

class _FieldLabel extends StatelessWidget {
  const _FieldLabel(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(left: 4, bottom: 8),
        child: Text(context.tr(text),
            style: RText.footnoteEmph.withColor(RColors.textSecondary)),
      );
}

class _TextLink extends StatelessWidget {
  const _TextLink(this.text, {required this.onTap, this.emphasized = false});
  final String text;
  final VoidCallback? onTap;
  final bool emphasized;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
            child: Text(context.tr(text),
                style: (emphasized ? RText.subheadlineEmph : RText.footnoteEmph)
                    .withColor(RColors.radar)),
          ),
        ),
      );
}

/// "──── ou com seu email ────"
class _OrDivider extends StatelessWidget {
  const _OrDivider({required this.label});
  final String label;

  @override
  Widget build(BuildContext context) => Row(children: [
        const Expanded(child: Divider(color: RColors.separator, height: 1)),
        Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Text(label,
                style: RText.footnote.withColor(RColors.textTertiary))),
        const Expanded(child: Divider(color: RColors.separator, height: 1)),
      ]);
}

/// Botão de login social: cartão escuro com borda e o logo do serviço.
class _SocialButton extends StatelessWidget {
  const _SocialButton(
      {required this.label, required this.icon, required this.onPressed});
  final String label;
  final IconData icon;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => Opacity(
        opacity: onPressed == null ? 0.5 : 1,
        child: Pressable(
          onTap: onPressed,
          child: Container(
            height: RSize.button,
            decoration: BoxDecoration(
              color: RColors.bgCard,
              borderRadius: BorderRadius.circular(RRadius.pill),
              border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, size: 20, color: RColors.textPrimary),
                const SizedBox(width: 10),
                Flexible(
                  child: Text(context.tr(label),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: RText.headline),
                ),
              ],
            ),
          ),
        ),
      );
}

/// Aviso de erro (vermelho) ou de confirmação (verde) logo acima do botão.
class _Notice extends StatelessWidget {
  const _Notice({required this.text, this.error = false});
  final String text;
  final bool error;

  @override
  Widget build(BuildContext context) {
    final color = error ? RColors.urgent : RColors.radar;
    return Semantics(
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        decoration: BoxDecoration(
          color: RColors.tint(color, 0.12),
          borderRadius: BorderRadius.circular(RRadius.field),
          border: Border.all(color: color.withValues(alpha: 0.35)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(error ? TablerIcons.alert_circle : TablerIcons.circle_check,
                size: 20, color: color),
            const SizedBox(width: 10),
            Expanded(
                child: Text(context.tr(text),
                    style: RText.subheadline.withColor(RColors.textPrimary))),
          ],
        ),
      ),
    );
  }
}

/// Botão no padrão da Apple (fundo branco no tema escuro, logo da Apple).
class _AppleButton extends StatelessWidget {
  const _AppleButton({required this.onPressed});
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => Opacity(
        opacity: onPressed == null ? 0.5 : 1,
        child: SizedBox(
          height: RSize.button,
          child: SignInWithAppleButton(
            onPressed: onPressed ?? () {},
            text: context.tr('Continuar com Apple'),
            height: RSize.button,
            style: SignInWithAppleButtonStyle.white,
            borderRadius: const BorderRadius.all(Radius.circular(RRadius.pill)),
          ),
        ),
      );
}

/// Aviso de aceite com links para os termos e a política (regra 5.1.1(i)).
class _LegalNotice extends StatelessWidget {
  const _LegalNotice();

  @override
  Widget build(BuildContext context) {
    final style = RText.caption1.withColor(RColors.textTertiary);
    Widget link(String text, String url) => Semantics(
          link: true,
          child: GestureDetector(
            onTap: () => PlatformServices.instance.openUrl(url),
            child: Text(context.tr(text),
                style: RText.caption1Emph
                    .withColor(RColors.textSecondary)
                    .copyWith(
                        decoration: TextDecoration.underline,
                        decorationColor: RColors.textTertiary)),
          ),
        );
    return Wrap(
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 4,
      runSpacing: 2,
      children: [
        Text(context.tr('Ao continuar, você concorda com os'), style: style),
        link('Termos de Uso', LegalLinks.terms),
        Text(context.tr('e a'), style: style),
        link('Política de Privacidade', LegalLinks.privacy),
      ],
    );
  }
}
