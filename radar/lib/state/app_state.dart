import 'dart:async';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../data/bip_history.dart';
import '../data/json.dart';
import '../data/api/http_repository.dart';
import '../data/local_store.dart';
import '../data/mock_data.dart';
import '../data/models.dart';
import '../data/repository.dart';
import '../data/video_script.dart';
import '../services/news_alerts.dart';
import '../services/platform_services.dart';
import '../services/web_push_stub.dart'
    if (dart.library.js_interop) '../services/web_push_web.dart';
import '../services/analytics.dart';
import '../l10n/app_copy.dart';
import '../theme/tokens.dart';
import '../utils/format.dart';
import '../services/streak_reminder.dart';
import '../services/streak_widgets.dart';

class ToastData {
  const ToastData(this.id, this.message, {this.actionLabel, this.onAction});
  final int id;
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;
}

/// Estado global do app (preferências, salvos, alertas, overlays).
/// ChangeNotifier puro pra não amarrar a equipe a uma lib.
///
/// Persistência: toda mudança é salva no aparelho ([LocalStore]) com debounce.
/// Sincronização: ações do usuário (salvar, seguir, preferências…) também vão pro
/// backend via [RadarRepository], sem travar a interface. Se falhar, o estado local vale.
class AppState extends ChangeNotifier {
  AppState({this.onboarded = false, RadarRepository? repo, this.store})
      : repo = repo ?? Repo.instance;

  final RadarRepository repo;
  final LocalStore? store;

  bool onboarded;
  String? pendingSharedArticle;
  late final _language =
      ValueNotifier(AppLanguage.fromCode(store?.appLanguage));
  ValueListenable<AppLanguage> get languageListenable => _language;
  AppLanguage get language => _language.value;

  void setLanguage(AppLanguage language) {
    if (_language.value == language) return;
    _language.value = language;
    unawaited(store?.writeAppLanguage(language.code));
    rescheduleStreakReminder();
    notifyListeners();
  }

  // Usuário
  String userName = 'Leitor';
  String userBio = '';
  Uint8List? userAvatar;
  String userHeadline = '';
  String userPronouns = '';

  /// @ da pessoa, sem o "@".
  String userHandle = '';
  String userLocation = '';
  String userWebsite = '';
  ProfileAccent userAccent = ProfileAccent.radar;
  bool isAdmin = false;
  bool isVerified = false;
  int? founderNumber;

  /// Id da conta (vai na página de assinatura para o pagamento cair nela).
  String? userId;
  bool isPro = false;

  /// Assinatura do Pro que ainda renova (dá para cancelar) e fim do período pago.
  bool proRenews = false;
  DateTime? proExpiresAt;
  int _profileRevision = 0;
  String? userEmail;
  bool get isAccount =>
      repo is HttpRepository && (repo as HttpRepository).api.store.isAccount;
  DateTime? memberSince;
  String get firstName => userName.split(' ').first;
  String get initials {
    final parts = userName.split(' ').where((p) => p.isNotEmpty).toList();
    if (parts.isEmpty) return '?';
    return (parts.length == 1
            ? parts.first[0]
            : '${parts.first[0]}${parts.last[0]}')
        .toUpperCase();
  }

  String get readerSince => monthYear(memberSince ?? DateTime.now());
  WeeklyStats _week = const WeeklyStats(
      scoops: 0,
      streakDays: 0,
      avgLeadMinutes: 0,
      perDay: [0, 0, 0, 0, 0, 0, 0]);
  WeeklyStats get week => _week;

  /// Toda mudança na semana também vai para os widgets da sequência e
  /// refaz o lembrete do Bip.
  set week(WeeklyStats value) {
    _week = value;
    StreakWidgets.update(value);
    rescheduleStreakReminder();
  }

  /// Lembrete do Bip quando a sequência diária ainda não foi renovada.
  bool streakReminder = true;

  /// Agenda (ou cancela) o aviso das 20h conforme a semana atual.
  void rescheduleStreakReminder() {
    unawaited(StreakReminder.schedule(
        StreakReminder.plan(_week, DateTime.now(), language: language),
        enabled: streakReminder));
  }

  /// Chave "Lembrete da sequência" do perfil. Ligar pede a permissão de
  /// notificações se ela ainda não foi dada.
  Future<void> setStreakReminder(bool on) async {
    streakReminder = on;
    notifyListeners();
    if (on) await NewsAlerts.requestPermission();
    rescheduleStreakReminder();
  }

  // Preferências (UserPrefs)
  final Set<NewsCategory> topics = {
    NewsCategory.ia,
    NewsCategory.seguranca,
    NewsCategory.programacao
  };
  AlertLevel alertLevel = AlertLevel.balanced;
  bool quietHours = true;
  bool urgentAlerts = true;
  bool communityAlerts = true;
  bool digest = true;
  bool showRumors = false; // rumores vêm desligados por padrão
  bool pushGranted = false;
  final Set<String> followedEntities = {};

  // Salvos
  final List<String> savedIds = [];
  final Set<String> archivedIds = {};

  /// Áudio-notícias guardadas para ouvir (aba Salvos), da mais nova à mais antiga.
  final List<PlaylistItem> playlist = [];
  int _playlistRevision = 0;

  /// Remoções ainda não enviadas: dá tempo de desfazer.
  final Map<String, Timer> _playlistRemovals = {};

  /// Matérias cuja leitura o leitor confirmou (botão "Li esta notícia").
  final Set<String> confirmedReads = {};
  final Map<String, double> readProgress = {};

  // Alertas e busca
  final List<AlertItem> alerts = [];
  int _alertsRevision = 0;
  final List<RecentSearch> recentSearches = [...mockRecentSearches];

  // Pop-ups
  bool communityJoined = false;
  DateTime? communityTeaserShownAt;
  int articlesOpened = 0;
  bool ratingAsked = false;
  bool demoBannerShown = false;

  /// Permissão para os recursos de IA pedidos pelo leitor (narração em áudio e
  /// tradução para outro idioma). null = ainda não perguntamos.
  bool? aiConsentChoice;
  bool get aiConsent => aiConsentChoice == true;

  // Conversas com o Bip, da mais recente para a mais antiga
  static const maxBipConversations = 30;
  final List<BipConversation> _bip = [];
  List<BipConversation> get bipHistory => [
        for (final c in _bip)
          if (c.hasAnswer) c
      ];
  bool hasBip(BipConversation c) => _bip.contains(c);

  /// Guarda a conversa no aparelho. Só entra na lista com [start]: a resposta
  /// que chega depois de a pessoa apagar a conversa (ou sair da conta) não a
  /// traz de volta.
  void saveBip(BipConversation c, {bool start = false}) {
    if (_disposed || (!start && !_bip.contains(c))) return;
    c.updatedAt = DateTime.now();
    _bip
      ..remove(c)
      ..insert(0, c);
    if (_bip.length > maxBipConversations) _bip.removeLast();
    _bipChanged();
  }

  void deleteBip(BipConversation c) {
    _bip.remove(c);
    _bipChanged();
  }

  void clearBip() {
    _bip.clear();
    _bipChanged();
  }

  void _bipChanged() {
    unawaited(store?.writeBipHistory(_bip));
    notifyListeners();
  }

  // Roteiros de vídeo (Pro), do mais recente para o mais antigo
  static const maxScripts = 20;
  final List<VideoScript> _scripts = [];
  List<VideoScript> get scripts => List.unmodifiable(_scripts);

  /// Um roteiro está sendo escrito agora (continua mesmo se a tela for fechada).
  bool get writingScript => _scriptJob != null;
  Object? _scriptJob;

  /// Pede o roteiro ao Bip e guarda no aparelho assim que chega: ele já contou na cota do
  /// dia. Devolve null se a pessoa saiu da conta nesse meio-tempo.
  Future<VideoScript?> writeScript(List<String> articleIds,
      {required ScriptFormat format, required ScriptTone tone}) async {
    final job = _scriptJob = Object();
    notifyListeners();
    try {
      final script = await repo.videoScript(articleIds,
          format: format, tone: tone, language: language.code);
      if (_disposed || _scriptJob != job) return null;
      _scripts.insert(0, script);
      if (_scripts.length > maxScripts) _scripts.removeLast();
      unawaited(store?.writeVideoScripts(_scripts));
      return script;
    } on RepoException catch (e) {
      // O Pro venceu ou foi retirado: a tela passa a mostrar o convite.
      if (e.statusCode == 403) unawaited(refreshPlan());
      rethrow;
    } finally {
      if (_scriptJob == job) {
        _scriptJob = null;
        if (!_disposed) notifyListeners();
      }
    }
  }

  void deleteScript(VideoScript script) {
    final at = _scripts.indexOf(script);
    if (at < 0) return;
    _scripts.removeAt(at);
    _scriptsChanged();
    showToast('Roteiro excluído.', actionLabel: 'Desfazer', onAction: () {
      _scripts.insert(at.clamp(0, _scripts.length), script);
      _scriptsChanged();
    });
  }

  void _scriptsChanged() {
    unawaited(store?.writeVideoScripts(_scripts));
    notifyListeners();
  }

  // Overlays globais (toast, banner urgente e fogo da sequência)
  final toast = ValueNotifier<ToastData?>(null);
  final banner = ValueNotifier<Article?>(null);

  /// Dias de sequência que o fogo está comemorando na tela (a cada 10).
  final streakFire = ValueNotifier<int?>(null);
  String? _streakFireDay;
  Timer? _toastTimer;
  Timer? _bannerTimer;
  Timer? _persistTimer;
  Timer? _prefsTimer;
  int _toastSeq = 0;
  bool _disposed = false;

  void _applyProfile(UserProfile profile) {
    userName = profile.name;
    userEmail = profile.email;
    memberSince = profile.createdAt;
    userBio = profile.bio;
    userAvatar = profile.avatar;
    userHeadline = profile.headline;
    userPronouns = profile.pronouns;
    userHandle = profile.handle;
    userLocation = profile.location;
    userWebsite = profile.website;
    userAccent = ProfileAccent.fromKey(profile.accentColor);
    isAdmin = profile.admin;
    isVerified = profile.verified;
    founderNumber = profile.founderNumber;
    userId = profile.id;
    isPro = profile.pro;
    proRenews = profile.proRenews;
    proExpiresAt = profile.proExpiresAt;
  }

  Timer? _proTimer;
  bool _checkingPlan = false;

  /// Consulta o plano de novo (volta ao app, Perfil aberto, pagamento em andamento) e avisa
  /// quando o Pro acabou de ser liberado. Sem internet, fica o que já estava na tela.
  Future<void> refreshPlan() async {
    if (!isAccount || _checkingPlan || _disposed) return;
    _checkingPlan = true;
    final revision = _profileRevision;
    try {
      final me = await repo.me();
      if (_disposed || revision != _profileRevision) return;
      if (me.pro == isPro &&
          me.proRenews == proRenews &&
          me.proExpiresAt == proExpiresAt) {
        return;
      }
      final unlocked = me.pro && !isPro;
      _applyProfile(me);
      _schedulePersist();
      notifyListeners();
      if (unlocked) showToast('NewsHertz Pro liberado!');
    } on Object catch (e) {
      debugPrint('[state] plano não atualizado: $e');
    } finally {
      _checkingPlan = false;
      if (isPro) _stopWaitingForPro();
    }
  }

  /// Depois de abrir o pagamento, confere o plano de tempos em tempos até o Pro chegar. No
  /// iPhone a página abre por cima do app, e fechá-la não conta como voltar para ele.
  void waitForPro() {
    _stopWaitingForPro();
    if (!isAccount || isPro) return;
    _proTimer = Timer.periodic(const Duration(seconds: 10), (timer) {
      if (timer.tick >= 90) _stopWaitingForPro(); // 15 minutos
      unawaited(refreshPlan());
    });
  }

  void _stopWaitingForPro() {
    _proTimer?.cancel();
    _proTimer = null;
  }

  /// Cancela a renovação do Pro; o que já foi pago continua valendo.
  Future<void> cancelPro() async {
    final repository = repo;
    if (repository is! HttpRepository || !isAccount) {
      throw const RepoException('Entre na conta para cancelar o Pro.');
    }
    final revision = ++_profileRevision;
    try {
      await repository.api.delete('/v1/me/pro');
    } on RepoException catch (e) {
      // 404: já não havia assinatura (cancelada em outro aparelho).
      if (e.statusCode != 404) rethrow;
    }
    if (_disposed || revision != _profileRevision) return;
    proRenews = false;
    _schedulePersist();
    notifyListeners();
  }

  Future<void> updateProfile(
      {required String name,
      required String bio,
      Uint8List? avatar,
      bool removeAvatar = false,
      String? headline,
      String? pronouns,
      String? location,
      String? website,
      ProfileAccent? accent,
      String? handle}) async {
    final repository = repo;
    if (repository is! HttpRepository || !isAccount) {
      throw const RepoException('Entre na conta para editar o perfil.');
    }
    final revision = ++_profileRevision;
    final result = await repository.updateProfile(
        name: name,
        bio: bio,
        avatar: avatar,
        removeAvatar: removeAvatar,
        headline: headline,
        pronouns: pronouns,
        location: location,
        website: website,
        accentColor: accent?.key,
        handle: handle);
    if (_disposed || revision != _profileRevision) return;
    _applyProfile(result);
    _schedulePersist();
    notifyListeners();
  }

  int get unreadAlerts => alerts.where((a) => a.unread).length;

  UserPrefs get prefs => UserPrefs(
        topics: topics.toList(),
        alertLevel: alertLevel,
        digestTimes: digest ? const ['08:00', '19:00'] : const [],
        quietHours: quietHours ? (from: '23:00', to: '07:00') : null,
        showRumors: showRumors,
        urgentAlerts: urgentAlerts,
        communityAlerts: communityAlerts,
        followedEntities: followedEntities.toList(),
      );

  // ---- Inicialização

  /// Lê o estado salvo no aparelho. Rápido; chame antes do runApp.
  void restore() {
    _bip
      ..clear()
      ..addAll(store?.bipHistory() ?? const []);
    _scripts
      ..clear()
      ..addAll(store?.videoScripts() ?? const []);
    final j = store?.readState();
    if (j == null) return;
    try {
      _fromJson(j);
      if (!isAccount) onboarded = false;
    } on Object catch (e) {
      debugPrint('[state] estado local inválido, ignorando: $e');
    }
  }

  /// Busca perfil, estatísticas, alertas e (na primeira vez) os salvos no backend.
  /// Não bloqueia a interface: cada parte atualiza a tela quando chega.
  Future<void> refreshRemote() async {
    await Future.wait([
      _try(() async {
        final revision = _profileRevision;
        final me = await repo.me();
        if (revision == _profileRevision) _applyProfile(me);
      }),
      _try(() async {
        week = await repo.weeklyStats();
        await StreakWidgets.linkIosDevice(repo.registerWidgetDevice);
      }),
      refreshAlerts(),
      refreshPlaylist(),
      if (savedIds.isEmpty && store?.readState()?['savedIds'] == null)
        _try(() async {
          final entries = await repo.saved()
            ..sort((a, b) => b.savedAt.compareTo(a.savedAt));
          savedIds
            ..clear()
            ..addAll(entries.map((e) => e.articleId));
          archivedIds
              .addAll(entries.where((e) => e.archived).map((e) => e.articleId));
          readProgress
              .addAll({for (final e in entries) e.articleId: e.progress});
        }),
    ]);
    if (!_disposed) notifyListeners();
    // Garante o conteúdo dos salvos no cache offline.
    await _try(() => repo.articles(savedIds));
    await _cacheSavedArticles();
  }

  /// Traz os alertas de novo (ao voltar para o app e ao abrir a central).
  Future<void> refreshAlerts() => _try(() async {
        final revision = _alertsRevision;
        final list = await repo.alerts();
        // Leu um alerta ou trocou de conta durante a busca: a lista é velha.
        if (_disposed || revision != _alertsRevision) return;
        // Cópia: o repositório pode devolver a própria lista dele.
        final fresh = List.of(list);
        alerts
          ..clear()
          ..addAll(fresh);
        notifyListeners();
      });

  /// A sessão da conta foi recusada pelo servidor: avisa o leitor. Os dados
  /// ficam no aparelho até ele entrar de novo. Quem chama leva ao login.
  void handleSessionExpired() {
    if (_disposed) return;
    showToast('Sua sessão expirou. Entre novamente.');
  }

  /// Limpa dados privados antes de carregar outra identidade neste aparelho.
  Future<void> reloadIdentity({bool refresh = true}) async {
    _prefsTimer?.cancel();
    _persistTimer?.cancel();
    onboarded = false;
    _stopWaitingForPro();
    _profileRevision++;
    userName = 'Leitor';
    userEmail = null;
    userBio = '';
    userAvatar = null;
    userHeadline = '';
    userPronouns = '';
    userHandle = '';
    userLocation = '';
    userWebsite = '';
    userAccent = ProfileAccent.radar;
    isAdmin = false;
    isVerified = false;
    founderNumber = null;
    userId = null;
    isPro = false;
    proRenews = false;
    proExpiresAt = null;
    memberSince = null;
    week = const WeeklyStats(
        scoops: 0,
        streakDays: 0,
        avgLeadMinutes: 0,
        perDay: [0, 0, 0, 0, 0, 0, 0]);
    savedIds.clear();
    archivedIds.clear();
    _playlistRevision++;
    for (final timer in _playlistRemovals.values) {
      timer.cancel();
    }
    _playlistRemovals.clear();
    playlist.clear();
    confirmedReads.clear();
    readProgress.clear();
    _alertsRevision++;
    alerts.clear();
    followedEntities.clear();
    recentSearches.clear();
    _bip.clear();
    _scripts.clear();
    _scriptJob = null;
    _streakFireDay = null;
    streakFire.value = null;
    topics
      ..clear()
      ..addAll(
          [NewsCategory.ia, NewsCategory.seguranca, NewsCategory.programacao]);
    alertLevel = AlertLevel.balanced;
    digest = true;
    quietHours = true;
    showRumors = false;
    urgentAlerts = true;
    communityAlerts = true;
    communityJoined = false;
    communityTeaserShownAt = null;
    articlesOpened = 0;
    ratingAsked = false;
    aiConsentChoice = null;
    repo.resetCache();
    await store?.clearUserData();
    if (!refresh) {
      notifyListeners();
      return;
    }
    await _try(() async {
      final remotePrefs = await repo.prefs();
      if (remotePrefs != null) {
        // Preferências salvas no servidor = onboarding já feito nesta conta.
        if (isAccount) onboarded = true;
        topics
          ..clear()
          ..addAll(remotePrefs.topics);
        alertLevel = remotePrefs.alertLevel;
        digest = remotePrefs.digestTimes.isNotEmpty;
        quietHours = remotePrefs.quietHours != null;
        showRumors = remotePrefs.showRumors;
        urgentAlerts = remotePrefs.urgentAlerts;
        communityAlerts = remotePrefs.communityAlerts;
        followedEntities.addAll(remotePrefs.followedEntities);
      }
    });
    await refreshRemote();
    notifyListeners();
  }

  Future<void> _try(Future<void> Function() f) async {
    try {
      await f();
    } on Object catch (e) {
      debugPrint('[state] falha ao sincronizar: $e');
    }
  }

  /// Dispara a chamada ao backend sem esperar. Erro só vai pro log.
  void _sync(Future<void> Function() f) => unawaited(_try(f));

  @override
  void notifyListeners() {
    super.notifyListeners();
    _schedulePersist();
  }

  void _schedulePersist() {
    if (store == null) return;
    _persistTimer?.cancel();
    _persistTimer = Timer(const Duration(milliseconds: 400), persistNow);
  }

  Future<void> persistNow() async {
    _persistTimer?.cancel();
    await store?.writeState(_toJson());
  }

  /// Preferências mudam em rajadas (toggles); manda pro backend 1 s depois da última.
  void _schedulePrefsSync() {
    if (!isAccount) return;
    if (!onboarded) return;
    _prefsTimer?.cancel();
    _prefsTimer = Timer(
        const Duration(seconds: 1), () => _sync(() => repo.savePrefs(prefs)));
  }

  Future<void> _cacheSavedArticles() async {
    final s = store;
    if (s == null) return;
    await s.cacheSavedArticles(
        savedIds.map(repo.byId).whereType<Article>().toList());
  }

  Json _toJson() => {
        'onboarded': onboarded,
        'userName': userName,
        'userBio': userBio,
        'userHeadline': userHeadline,
        'userPronouns': userPronouns,
        'userHandle': userHandle,
        'userLocation': userLocation,
        'userWebsite': userWebsite,
        'userAccent': userAccent.key,
        'isAdmin': isAdmin,
        'isVerified': isVerified,
        'founderNumber': founderNumber,
        'userId': userId,
        'isPro': isPro,
        'proRenews': proRenews,
        'proExpiresAt': proExpiresAt?.toUtc().toIso8601String(),
        'memberSince': memberSince?.toUtc().toIso8601String(),
        'week': week.toJson(),
        'prefs': prefs.toJson(),
        'pushGranted': pushGranted,
        'streakReminder': streakReminder,
        'savedIds': savedIds,
        'archivedIds': archivedIds.toList(),
        'confirmedReads': confirmedReads.toList(),
        'readProgress': readProgress,
        'recentSearches': [for (final r in recentSearches) r.toJson()],
        'communityJoined': communityJoined,
        'communityTeaserShownAt':
            communityTeaserShownAt?.toUtc().toIso8601String(),
        'articlesOpened': articlesOpened,
        'ratingAsked': ratingAsked,
        if (_streakFireDay != null) 'streakFireDay': _streakFireDay,
        if (aiConsentChoice != null) 'aiConsent': aiConsentChoice,
      };

  void _fromJson(Json j) {
    onboarded = j.boolean('onboarded');
    userName = j.strOrNull('userName') ?? userName;
    userBio = j.strOrNull('userBio') ?? '';
    userHeadline = j.strOrNull('userHeadline') ?? '';
    userPronouns = j.strOrNull('userPronouns') ?? '';
    userHandle = j.strOrNull('userHandle') ?? '';
    userLocation = j.strOrNull('userLocation') ?? '';
    userWebsite = j.strOrNull('userWebsite') ?? '';
    userAccent = ProfileAccent.fromKey(j.strOrNull('userAccent'));
    isAdmin = j.boolean('isAdmin');
    isVerified = j.boolean('isVerified');
    founderNumber = j.intOrNull('founderNumber');
    userId = j.strOrNull('userId');
    isPro = j.boolean('isPro');
    proRenews = j.boolean('proRenews');
    proExpiresAt = j['proExpiresAt'] == null ? null : j.date('proExpiresAt');
    memberSince = j['memberSince'] == null ? null : j.date('memberSince');
    streakReminder = j.boolean('streakReminder', fallback: true);
    if (j['week'] is Map) week = WeeklyStats.fromJson(j.obj('week'));
    if (j['prefs'] is Map) {
      final p = UserPrefs.fromJson(j.obj('prefs'));
      topics
        ..clear()
        ..addAll(p.topics);
      alertLevel = p.alertLevel;
      digest = p.digestTimes.isNotEmpty;
      quietHours = p.quietHours != null;
      showRumors = p.showRumors;
      urgentAlerts = p.urgentAlerts;
      communityAlerts = p.communityAlerts;
      followedEntities
        ..clear()
        ..addAll(p.followedEntities);
    }
    pushGranted = j.boolean('pushGranted');
    savedIds
      ..clear()
      ..addAll(j.list('savedIds').cast<String>());
    archivedIds
      ..clear()
      ..addAll(j.list('archivedIds').cast<String>());
    confirmedReads
      ..clear()
      ..addAll(j['confirmedReads'] is List
          ? j.list('confirmedReads').cast<String>()
          : const <String>[]);
    readProgress
      ..clear()
      ..addAll({
        for (final e in ((j['readProgress'] as Map?) ?? const {}).entries)
          e.key as String: (e.value as num).toDouble(),
      });
    if (j['recentSearches'] is List) {
      recentSearches
        ..clear()
        ..addAll(j.objects('recentSearches').map(RecentSearch.fromJson));
    }
    communityJoined = j.boolean('communityJoined');
    communityTeaserShownAt = j['communityTeaserShownAt'] == null
        ? null
        : j.date('communityTeaserShownAt');
    articlesOpened = j.integer('articlesOpened', fallback: 0);
    ratingAsked = j.boolean('ratingAsked');
    _streakFireDay = j.strOrNull('streakFireDay');
    final ai = j['aiConsent'];
    aiConsentChoice = ai is bool ? ai : null;
  }

  // ---- Onboarding
  void toggleTopic(NewsCategory c) {
    topics.contains(c) ? topics.remove(c) : topics.add(c);
    HapticFeedback.selectionClick();
    notifyListeners();
    _schedulePrefsSync();
  }

  void setAlertLevel(AlertLevel level) {
    alertLevel = level;
    notifyListeners();
    _schedulePrefsSync();
  }

  void setQuietHours(bool v) {
    quietHours = v;
    notifyListeners();
    _schedulePrefsSync();
  }

  void setPushGranted(bool v) {
    pushGranted = v;
    notifyListeners();
  }

  /// Chave "Notícias novas" do perfil: ligar pede a permissão do sistema e
  /// inicia a checagem em segundo plano; desligar cancela.
  Future<void> setNewsAlerts(bool on) async {
    if (!on) {
      setPushGranted(false);
      await PlatformServices.instance.disablePush();
      _schedulePersist();
      return;
    }
    // No PWA a inscrição passa pela rede e pode levar segundos: a chave liga
    // na hora e volta se não der certo.
    if (kIsWeb) setPushGranted(true);
    final granted = await PlatformServices.instance.requestPushPermission();
    setPushGranted(granted);
    _schedulePersist();
    if (!granted && kIsWeb) {
      showToast(WebPush.permitted
          ? 'Não deu para ativar as notificações agora. Tenta de novo mais tarde.'
          : WebPush.supported
              ? 'Permita as notificações do NewsHertz nos ajustes do aparelho.'
              : 'No iPhone, adicione o NewsHertz à Tela de Início para receber notificações.');
    }
  }

  void completeOnboarding() {
    if (!isAccount) return;
    onboarded = true;
    notifyListeners();
    _sync(() => repo.savePrefs(prefs));
  }

  void resetOnboarding() {
    onboarded = false;
    notifyListeners();
  }

  // ---- Ajustes
  void setUrgentAlerts(bool v) {
    urgentAlerts = v;
    notifyListeners();
    _schedulePrefsSync();
  }

  void setCommunityAlerts(bool v) {
    communityAlerts = v;
    notifyListeners();
    _schedulePrefsSync();
  }

  void setDigest(bool v) {
    digest = v;
    notifyListeners();
    _schedulePrefsSync();
  }

  void setShowRumors(bool v) {
    showRumors = v;
    notifyListeners();
    _schedulePrefsSync();
  }

  // ---- Salvos
  bool isSaved(String id) => savedIds.contains(id);

  /// Retorna true se a matéria ficou salva.
  bool toggleSave(String id) {
    final saved = !savedIds.contains(id);
    if (saved) {
      savedIds.insert(0, id);
    } else {
      savedIds.remove(id);
      readProgress.remove(id);
    }
    archivedIds.remove(id);
    HapticFeedback.lightImpact();
    notifyListeners();
    _sync(() => repo.setSaved(id, saved: saved));
    unawaited(_cacheSavedArticles());
    return saved;
  }

  void archive(String id) {
    archivedIds.add(id);
    notifyListeners();
    _sync(() => repo.setSaved(id, saved: true, archived: true));
  }

  void unarchive(String id) {
    archivedIds.remove(id);
    notifyListeners();
    _sync(() => repo.setSaved(id, saved: true, archived: false));
  }

  // ---- Playlist de áudio-notícias
  bool inPlaylist(String id) => playlist.any((item) => item.articleId == id);

  /// Traz a playlist do backend (e a situação de cada narração).
  Future<void> refreshPlaylist() => _try(() async {
        final revision = _playlistRevision;
        final items = await repo.audioPlaylist();
        // Mudou enquanto a resposta vinha: a próxima consulta acerta.
        if (_disposed || revision != _playlistRevision) return;
        playlist
          ..clear()
          ..addAll(
              items.where((i) => !_playlistRemovals.containsKey(i.articleId)));
        notifyListeners();
      });

  /// Guarda o áudio na playlist; se a matéria ainda não foi narrada, a
  /// narração começa agora. Também serve para tentar de novo.
  Future<void> addToPlaylist(String id, {String? fullText}) async {
    _playlistRemovals.remove(id)?.cancel();
    final isNew = !inPlaylist(id);
    final identity = userId;
    try {
      final audio = await repo.addToPlaylist(id, fullText: fullText);
      if (_disposed || identity != userId) return;
      if (audio.state == AudioState.unavailable) {
        showToast('Áudio indisponível para esta matéria.');
        return;
      }
      _playlistRevision++;
      final at = playlist.indexWhere((item) => item.articleId == id);
      at < 0
          ? playlist.insert(0, PlaylistItem(id, audio))
          : playlist[at] = PlaylistItem(id, audio);
      notifyListeners();
      if (isNew) {
        HapticFeedback.lightImpact();
        showToast('Áudio salvo na playlist');
      }
    } on RepoException catch (e) {
      if (!_disposed) showToast(e.message);
    }
  }

  void removeFromPlaylist(String id) {
    final at = playlist.indexWhere((item) => item.articleId == id);
    if (at < 0) return;
    final item = playlist.removeAt(at);
    _playlistRevision++;
    _playlistRemovals[id] = Timer(const Duration(seconds: 6), () {
      _playlistRemovals.remove(id);
      _playlistRevision++;
      _sync(() => repo.removeFromPlaylist(id));
    });
    notifyListeners();
    showToast('Áudio removido da playlist', actionLabel: 'Desfazer',
        onAction: () {
      final pending = _playlistRemovals.remove(id);
      if (pending == null) return;
      pending.cancel();
      _playlistRevision++;
      playlist.insert(at.clamp(0, playlist.length), item);
      notifyListeners();
    });
  }

  // ---- Leitura confirmada
  bool isReadConfirmed(String id) => confirmedReads.contains(id);

  /// Consulta o backend quando o aparelho ainda não sabe se a leitura foi
  /// confirmada (ex.: confirmada em outro aparelho).
  Future<void> refreshReadStatus(String id) async {
    if (confirmedReads.contains(id)) return;
    try {
      if (await repo.readConfirmed(id) && !_disposed) {
        confirmedReads.add(id);
        _schedulePersist();
        notifyListeners();
      }
    } on Object {
      // Sem conexão: o botão continua disponível.
    }
  }

  /// Confirma a leitura. Conta para a sequência de dias e os furos.
  Future<ReadConfirmation> confirmRead(String id) async {
    final result = await repo.confirmRead(id);
    if (_disposed) return result;
    final isNew = !result.alreadyRead && !confirmedReads.contains(id);
    confirmedReads.add(id);
    if (result.stats case final stats?) {
      week = stats;
    } else if (isNew) {
      week = _withLocalRead(week, scoop: result.scoop);
    }
    if (isNew) _celebrateStreak();
    _schedulePersist();
    notifyListeners();
    return result;
  }

  /// Fogo na tela a cada 10 dias de sequência, uma vez no dia.
  void _celebrateStreak() {
    final days = week.streakDays;
    final now = DateTime.now();
    final today = '${now.year}-${now.month}-${now.day}';
    if (days <= 0 || days % 10 != 0 || _streakFireDay == today) return;
    _streakFireDay = today;
    streakFire.value = days;
  }

  /// Sem backend (modo demonstração): soma a leitura de hoje localmente.
  static WeeklyStats _withLocalRead(WeeklyStats w, {required bool scoop}) {
    final today = DateTime.now().weekday - 1;
    final perDay = [...w.perDay];
    final firstToday = perDay[today] == 0;
    perDay[today]++;
    return WeeklyStats(
        scoops: w.scoops + (scoop ? 1 : 0),
        streakDays: w.streakDays + (firstToday ? 1 : 0),
        avgLeadMinutes: w.avgLeadMinutes,
        perDay: perDay);
  }

  /// Progresso de leitura (0 a 1) de uma matéria salva. Só sobe, nunca desce.
  void setReadProgress(String id, double progress) {
    if (!isSaved(id)) return;
    final p = progress.clamp(0.0, 1.0);
    final old = readProgress[id] ?? 0;
    if (p - old < 0.05 && p < 1) return;
    readProgress[id] = p;
    notifyListeners();
    _sync(() => repo.setSaved(id, saved: true, progress: p));
  }

  // ---- Seguir
  bool isFollowingEntity(String id) => followedEntities.contains(id);

  void toggleFollowEntity(String id) {
    final following = !followedEntities.contains(id);
    following ? followedEntities.add(id) : followedEntities.remove(id);
    HapticFeedback.lightImpact();
    notifyListeners();
    _sync(() => repo.setFollowing(id, following: following));
  }

  void toggleFollowTopic(NewsCategory c) {
    topics.contains(c) ? topics.remove(c) : topics.add(c);
    HapticFeedback.lightImpact();
    notifyListeners();
    _schedulePrefsSync();
  }

  // ---- Alertas
  void markAlertRead(String id) {
    _alertsRevision++;
    for (final a in alerts) {
      if (a.id == id) a.unread = false;
    }
    notifyListeners();
    _sync(() => repo.markAlertsRead([id]));
  }

  void markAllAlertsRead() {
    _alertsRevision++;
    final ids = [
      for (final a in alerts)
        if (a.unread) a.id
    ];
    for (final a in alerts) {
      a.unread = false;
    }
    HapticFeedback.lightImpact();
    notifyListeners();
    if (ids.isNotEmpty) _sync(() => repo.markAlertsRead(ids));
  }

  // ---- Busca
  void addRecentSearch(String text) {
    final t = text.trim();
    if (t.isEmpty) return;
    recentSearches.removeWhere((r) => r.text == t);
    recentSearches.insert(0, RecentSearch(t));
    if (recentSearches.length > 8) recentSearches.removeLast();
    notifyListeners();
  }

  void clearRecentSearches() {
    recentSearches.clear();
    notifyListeners();
  }

  // ---- Avaliação e comunidade
  void registerArticleOpened() {
    articlesOpened++;
    _schedulePersist();
  }

  /// Pede avaliação depois de um momento positivo: terminar de ler a 3ª matéria.
  bool get shouldAskRating => !ratingAsked && articlesOpened >= 3;

  void setAiConsent(bool value) {
    aiConsentChoice = value;
    notifyListeners();
    _schedulePersist();
  }

  void markRatingAsked() {
    ratingAsked = true;
    _schedulePersist();
  }

  /// Convite para a Comunidade: no máximo uma vez a cada 14 dias.
  bool get canShowCommunityTeaser =>
      !communityJoined &&
      (communityTeaserShownAt == null ||
          DateTime.now().difference(communityTeaserShownAt!).inDays >= 14);

  void markCommunityTeaserShown() {
    communityTeaserShownAt = DateTime.now();
    _schedulePersist();
  }

  /// Quem já abriu a Comunidade não precisa mais do convite.
  void openedCommunity() {
    if (communityJoined) return;
    communityJoined = true;
    Analytics.log('community_opened');
    _schedulePersist();
  }

  // ---- Overlays
  void showToast(String message,
      {String? actionLabel, VoidCallback? onAction}) {
    _toastTimer?.cancel();
    toast.value = ToastData(++_toastSeq, message,
        actionLabel: actionLabel, onAction: onAction);
    _toastTimer = Timer(const Duration(seconds: 3), hideToast);
  }

  void hideToast() {
    _toastTimer?.cancel();
    toast.value = null;
  }

  void showBanner(Article article) {
    _bannerTimer?.cancel();
    banner.value = article;
    HapticFeedback.mediumImpact();
    _bannerTimer = Timer(const Duration(seconds: 6), dismissBanner);
  }

  void dismissBanner() {
    _bannerTimer?.cancel();
    banner.value = null;
  }

  @override
  void dispose() {
    for (final MapEntry(key: id, value: timer) in _playlistRemovals.entries) {
      timer.cancel();
      _sync(() => repo.removeFromPlaylist(id));
    }
    _playlistRemovals.clear();
    _language.dispose();
    _disposed = true;
    _stopWaitingForPro();
    _toastTimer?.cancel();
    _bannerTimer?.cancel();
    _persistTimer?.cancel();
    _prefsTimer?.cancel();
    toast.dispose();
    banner.dispose();
    streakFire.dispose();
    super.dispose();
  }
}

/// Dá acesso ao [AppState] pela árvore de widgets.
class AppScope extends InheritedNotifier<AppState> {
  const AppScope({super.key, required AppState state, required super.child})
      : super(notifier: state);

  /// Lê e reconstrói quando o estado muda.
  static AppState of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppScope>()!.notifier!;

  /// Lê sem se inscrever (use em callbacks e initState).
  static AppState read(BuildContext context) =>
      (context.getElementForInheritedWidgetOfExactType<AppScope>()!.widget
              as AppScope)
          .notifier!;
}
