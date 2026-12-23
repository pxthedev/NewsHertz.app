import 'package:flutter_tabler_icons/flutter_tabler_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../data/repository.dart';
import '../l10n/app_copy.dart';
import '../services/supabase_bridge.dart';
import '../state/app_state.dart';
import '../theme/tokens.dart';
import '../widgets/account_widgets.dart';
import '../widgets/bip.dart';
import '../widgets/delete_account_button.dart';
import '../widgets/primitives.dart';
import '../widgets/sign_out_button.dart';
import 'account_auth.dart';

/// O cadastro tem um passo por vez: email, senha e nome.
enum _View { login, email, password, name, forgot, sent, reset }

class AccountScreen extends StatefulWidget {
  const AccountScreen({super.key, this.resetToken, this.register = false});
  final bool register;
  final String? resetToken;
  @override
  State<AccountScreen> createState() => _AccountScreenState();
}

class _AccountScreenState extends State<AccountScreen>
    with AccountAuth<AccountScreen> {
  static const _minPassword = 8;
  static final _emailPattern = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$');

  final _name = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  late final _View _first = widget.resetToken != null
      ? _View.reset
      : widget.register
          ? _View.email
          : _View.login;
  late _View _view = _first;
  bool _visible = false;

  @override
  void initState() {
    super.initState();
    for (final field in [_name, _email, _password]) {
      field.addListener(_typed);
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  /// O botão, a regra da senha e o Bip acompanham o que é digitado.
  void _typed() => setState(() {});

  bool get _emailOk => _emailPattern.hasMatch(_email.text.trim());
  bool get _passwordOk => _password.text.length >= _minPassword;

  bool get _canContinue => switch (_view) {
        _View.email || _View.forgot => _emailOk,
        _View.password || _View.reset => _passwordOk,
        _View.name => _name.text.trim().isNotEmpty,
        _View.login => _emailOk && _password.text.isNotEmpty,
        _View.sent => true,
      };

  int get _step => switch (_view) {
        _View.email => 1,
        _View.password => 2,
        _View.name => 3,
        _ => 0,
      };

  BipMood get _mood {
    if (error != null) return BipMood.alert;
    final secret = _view == _View.password ||
        _view == _View.reset ||
        (_view == _View.login && _password.text.isNotEmpty);
    if (!secret) return BipMood.neutral;
    return _visible ? BipMood.peeking : BipMood.covering;
  }

  void _go(_View view) {
    if (busy) return;
    setState(() {
      // A senha só acompanha a pessoa entre os passos do cadastro.
      final registering = view == _View.password || view == _View.name;
      if (!registering && view != _View.email) _password.clear();
      _view = view;
      _visible = false;
      error = null;
      message = null;
    });
  }

  _View? get _previous => switch (_view) {
        _View.password => _View.email,
        _View.name => _View.password,
        _View.forgot => _View.login,
        _View.sent => _View.forgot,
        _View.email when _first == _View.login => _View.login,
        _View.login when _first == _View.email => _View.email,
        _ => null,
      };

  void _back() {
    final previous = _previous;
    previous == null ? Navigator.of(context).maybePop() : _go(previous);
  }

  Future<void> _submit() async {
    if (busy || !_canContinue) return;
    switch (_view) {
      case _View.email:
        _go(_View.password);
      case _View.password:
        _go(_View.name);
      case _View.sent:
        _go(_View.login);
      case _View.login:
        await runAccount(() async {
          requireApi();
          await api!.signIn(_email.text, _password.text);
          await finishAccount();
        });
      case _View.name:
        await runAccount(() async {
          requireApi();
          try {
            await api!.signUp(_name.text, _email.text, _password.text);
          } on RepoException catch (e) {
            // Email que já tem conta: volta ao passo em que dá para trocar.
            if (e.statusCode == 409 && mounted) {
              setState(() => _view = _View.email);
            }
            rethrow;
          }
          await finishAccount(ready: true);
        });
      case _View.forgot:
        await runAccount(() async {
          requireApi();
          await api!.forgotPassword(_email.text);
          if (mounted) setState(() => _view = _View.sent);
        });
      case _View.reset:
        await runAccount(() async {
          requireApi();
          await api!.resetPassword(widget.resetToken!, _password.text);
          if (!mounted) return;
          setState(() {
            _password.clear();
            _visible = false;
            _view = _View.login;
            message = 'Senha alterada. Entre com sua nova senha.';
          });
        });
    }
  }

  Future<void> _link(bool apple) => runAccount(() async {
        requireApi();
        if (!SupabaseBridge.ready) {
          throw const RepoException(
              'O login social ainda não está disponível nesta versão. Use email e senha.');
        }
        final token = await SupabaseBridge.socialToken(apple: apple);
        await api!.linkSocial(token);
        if (mounted) setState(() => message = 'Acesso vinculado à sua conta.');
      });

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final account = state.isAccount &&
        !(api?.sessionExpired ?? false) &&
        widget.resetToken == null;
    if (account) return _accountView(context, state);
    final canGoBack = _previous != null || Navigator.of(context).canPop();
    final (title, subtitle) = switch (_view) {
      _View.login => (
          'Que bom te ver de novo',
          'Entre para continuar de onde parou.'
        ),
      _View.email => (
          'Qual é o seu email?',
          'É com ele que você entra no app.'
        ),
      _View.password => ('Crie uma senha', 'Pode digitar, eu não olho.'),
      _View.name => (
          'Como posso te chamar?',
          'Seu nome aparece no perfil e na comunidade.'
        ),
      _View.forgot => (
          'Vamos criar outra senha',
          'Informe seu email e eu te mando um link.'
        ),
      _View.sent => (
          'Confira seu email',
          'Se houver uma conta com esse endereço, o link chega em alguns minutos. Olhe também o spam.'
        ),
      _View.reset => ('Crie uma nova senha', 'Pode digitar, eu não olho.'),
    };
    return PopScope(
      canPop: _previous == null && !busy,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _back();
      },
      child: Scaffold(
        body: Stack(children: [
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
                child: LayoutBuilder(
                  builder: (context, box) {
                    // Teclado aberto ou tela baixa: os links rolam com o
                    // conteúdo e só o botão fica fixo.
                    final compact = box.maxHeight < 480;
                    return Column(children: [
                      _header(context, canGoBack),
                      Expanded(
                        child: ListView(
                          padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                          children: [
                            Align(
                              alignment: Alignment.centerLeft,
                              child: BipAvatar(
                                  size: compact ? 76 : 120,
                                  mood: _mood,
                                  idleLoops: 3),
                            ),
                            const SizedBox(height: 10),
                            Semantics(
                                header: true,
                                child: Text(context.tr(title),
                                    style: RText.title1)),
                            const SizedBox(height: 6),
                            Text(context.tr(subtitle),
                                style: RText.callout
                                    .withColor(RColors.textSecondary)),
                            const SizedBox(height: 18),
                            ..._content(context),
                            if (error != null) ...[
                              const SizedBox(height: 16),
                              AccountNotice(text: error!, error: true),
                            ],
                            if (message != null) ...[
                              const SizedBox(height: 16),
                              AccountNotice(text: message!),
                            ],
                            if (compact) _links(context),
                          ],
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                        child:
                            Column(mainAxisSize: MainAxisSize.min, children: [
                          _button(),
                          if (!compact) _links(context),
                        ]),
                      ),
                    ]);
                  },
                ),
              ),
            ),
          ),
        ]),
      ),
    );
  }

  Widget _header(BuildContext context, bool canGoBack) => SizedBox(
        height: 52,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18),
          child: Row(children: [
            SizedBox(
              width: RSize.minTap,
              child: canGoBack
                  ? CircleButton(
                      icon: Icons.chevron_left,
                      label: context.tr('Voltar'),
                      onTap: busy ? null : _back)
                  : null,
            ),
            const SizedBox(width: 14),
            Expanded(
              child: _step == 0
                  ? const SizedBox.shrink()
                  : Semantics(
                      label: context.tr('Passo {n} de 3', {'n': _step}),
                      child: _Segments(filled: _step, total: 3, height: 4)),
            ),
            const SizedBox(width: 58),
          ]),
        ),
      );

  List<Widget> _content(BuildContext context) => switch (_view) {
        _View.login => [
            if (offersApple) ...[
              AppleButton(onPressed: busy ? null : () => social(true)),
              const SizedBox(height: 10),
            ],
            GoogleButton(onPressed: busy ? null : () => social(false)),
            const SizedBox(height: 18),
            OrDivider(label: context.tr('ou com seu email')),
            const SizedBox(height: 14),
            AutofillGroup(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _emailField(context, next: true),
                    const SizedBox(height: 14),
                    _passwordField(context),
                  ]),
            ),
          ],
        _View.email || _View.password => [
            // O email continua montado no passo da senha para o gerenciador de
            // senhas salvar os dois juntos.
            AutofillGroup(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ExcludeFocus(
                      excluding: _view != _View.email,
                      child: Offstage(
                          offstage: _view != _View.email,
                          child: _emailField(context, autofocus: true)),
                    ),
                    if (_view == _View.password) ...[
                      _passwordField(context, creating: true),
                      const SizedBox(height: 12),
                      _PasswordRule(
                          length: _password.text.length, min: _minPassword),
                    ],
                  ]),
            ),
          ],
        _View.name => [
            const _FieldLabel('Nome'),
            TextFormField(
                key: const ValueKey('name'),
                controller: _name,
                autofocus: true,
                decoration: _decoration(context, 'Seu nome'),
                textCapitalization: TextCapitalization.words,
                textInputAction: TextInputAction.done,
                autofillHints: const [AutofillHints.name],
                maxLength: 80,
                enabled: !busy,
                onEditingComplete: _submit),
          ],
        _View.forgot => [_emailField(context, autofocus: true)],
        _View.sent => const [],
        _View.reset => [
            AutofillGroup(child: _passwordField(context, creating: true)),
            const SizedBox(height: 12),
            _PasswordRule(length: _password.text.length, min: _minPassword),
          ],
      };

  Widget _emailField(BuildContext context,
          {bool next = false, bool autofocus = false}) =>
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const _FieldLabel('Email'),
        TextFormField(
            key: const ValueKey('email'),
            controller: _email,
            autofocus: autofocus,
            decoration: _decoration(context, 'voce@email.com'),
            keyboardType: TextInputType.emailAddress,
            textInputAction: next ? TextInputAction.next : TextInputAction.done,
            autofillHints: const [AutofillHints.username, AutofillHints.email],
            autocorrect: false,
            maxLength: 254,
            enabled: !busy,
            // Sem isto, "concluído" fecha o teclado entre um passo e outro.
            onEditingComplete: next ? null : _submit),
      ]);

  Widget _passwordField(BuildContext context, {bool creating = false}) =>
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const _FieldLabel('Senha'),
        TextFormField(
            key: const ValueKey('password'),
            controller: _password,
            autofocus: creating,
            decoration: _decoration(context, 'Sua senha',
                suffix: Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: TextButton(
                    onPressed: () => setState(() => _visible = !_visible),
                    child: Semantics(
                      label: context
                          .tr(_visible ? 'Ocultar senha' : 'Mostrar senha'),
                      excludeSemantics: true,
                      child: Text(context.tr(_visible ? 'Ocultar' : 'Mostrar'),
                          style:
                              RText.subheadlineEmph.withColor(RColors.radar)),
                    ),
                  ),
                )),
            obscureText: !_visible,
            enableSuggestions: false,
            autocorrect: false,
            textInputAction: TextInputAction.done,
            autofillHints: [
              creating ? AutofillHints.newPassword : AutofillHints.password
            ],
            enabled: !busy,
            onEditingComplete: _submit),
      ]);

  Widget _button() => RButton(
      busy
          ? 'Aguarde…'
          : switch (_view) {
              _View.login => 'Entrar',
              _View.email || _View.password => 'Continuar',
              _View.name => 'Criar conta',
              _View.forgot => 'Enviar link',
              _View.sent => 'Voltar para o login',
              _View.reset => 'Salvar nova senha',
            },
      onPressed: busy || !_canContinue ? null : _submit);

  Widget _links(BuildContext context) =>
      Column(mainAxisSize: MainAxisSize.min, children: [
        if (_view == _View.login)
          _TextLink('Esqueci minha senha',
              onTap: busy ? null : () => _go(_View.forgot)),
        if (_view == _View.login || _view == _View.email)
          Wrap(
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                  context.tr(_view == _View.login
                      ? 'Ainda não tem conta?'
                      : 'Já tem conta?'),
                  style: RText.subheadline.withColor(RColors.textSecondary)),
              _view == _View.login
                  ? _TextLink('Criar conta',
                      onTap: busy ? null : () => _go(_View.email),
                      emphasized: true)
                  : _TextLink('Entrar',
                      onTap: busy ? null : () => _go(_View.login),
                      emphasized: true),
            ],
          ),
        if (_view == _View.login) ...[
          const SizedBox(height: 4),
          const LegalNotice(),
        ],
      ]);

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
                    SocialButton(
                        label: 'Vincular Google',
                        icon: TablerIcons.brand_google,
                        onPressed: busy ? null : () => _link(false)),
                    if (offersApple) ...[
                      const SizedBox(height: 10),
                      SocialButton(
                          label: 'Vincular Apple',
                          icon: TablerIcons.brand_apple,
                          onPressed: busy ? null : () => _link(true)),
                    ],
                    const SizedBox(height: 16),
                  ],
                  const SignOutButton(),
                  const SizedBox(height: 12),
                  const DeleteAccountButton(),
                  if (error != null) ...[
                    const SizedBox(height: 16),
                    AccountNotice(text: error!, error: true),
                  ],
                  if (message != null) ...[
                    const SizedBox(height: 16),
                    AccountNotice(text: message!),
                  ],
                ],
              ),
            ),
          ),
        ),
      );
}

/// Campo do formulário: fundo de cartão, cantos arredondados e foco em verde.
InputDecoration _decoration(BuildContext context, String hint,
    {Widget? suffix}) {
  OutlineInputBorder border(Color color, [double width = 1]) =>
      OutlineInputBorder(
          borderRadius: BorderRadius.circular(RRadius.thumb),
          borderSide: BorderSide(color: color, width: width));
  return InputDecoration(
    hintText: context.tr(hint),
    hintStyle: RText.body.withColor(RColors.textTertiary),
    suffixIcon: suffix,
    filled: true,
    fillColor: RColors.bgCard,
    counterText: '',
    isDense: true,
    contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 17),
    border: border(RColors.bgControl),
    enabledBorder: border(RColors.bgControl),
    disabledBorder: border(RColors.separator),
    focusedBorder: border(RColors.radar, 1.5),
  );
}

/// Barrinhas que se acendem: passos do cadastro e caracteres da senha.
class _Segments extends StatelessWidget {
  const _Segments(
      {required this.filled, required this.total, required this.height});
  final int filled;
  final int total;
  final double height;

  @override
  Widget build(BuildContext context) => Row(children: [
        for (var i = 0; i < total; i++) ...[
          if (i > 0) const SizedBox(width: 5),
          Expanded(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              height: height,
              decoration: BoxDecoration(
                  color: i < filled ? RColors.radar : RColors.bgControl,
                  borderRadius: BorderRadius.circular(height)),
            ),
          ),
        ],
      ]);
}

/// Quanto falta para a senha valer, contado enquanto a pessoa digita.
class _PasswordRule extends StatelessWidget {
  const _PasswordRule({required this.length, required this.min});
  final int length;
  final int min;

  @override
  Widget build(BuildContext context) {
    final missing = min - length;
    final text = switch (missing) {
      <= 0 => context.tr('Tudo certo com a senha.'),
      1 => context.tr('Falta 1 caractere.'),
      _ when length == 0 => context.tr('Use pelo menos 8 caracteres.'),
      _ => context.tr('Faltam {n} caracteres.', {'n': missing}),
    };
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _Segments(filled: length, total: min, height: 5),
      const SizedBox(height: 8),
      Text(text,
          style: RText.footnote
              .withColor(missing <= 0 ? RColors.radar : RColors.textSecondary)),
    ]);
  }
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
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 12),
            child: Text(context.tr(text),
                style: (emphasized ? RText.subheadlineEmph : RText.footnoteEmph)
                    .withColor(RColors.radar)),
          ),
        ),
      );
}
