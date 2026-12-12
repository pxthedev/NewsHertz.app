import SwiftUI
import UIKit
import WidgetKit

// Widgets da tela inicial do iPhone. Notícias: pequeno (a notícia mais recente)
// e médio (as 3 mais recentes). Sequência de leitura: veja StreakWidget abaixo. O widget busca o feed sozinho na API, com um token
// anônimo próprio, e se renova a cada ~30 min (o iOS decide o momento exato).
// Tocar numa notícia abre a matéria no app (radar://materia/{id}).

struct Headline: Identifiable, Codable {
  let id: String
  let title: String
  let publisher: String
  let publishedAt: Date?

  var link: URL {
    let id = self.id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? self.id
    return URL(string: "radar://materia/\(id)?source=widget")!
  }
}

struct NewsEntry: TimelineEntry {
  let date: Date
  let headlines: [Headline]
}

enum NewsAPI {
  static var baseURL: String {
    let value = Bundle.main.object(forInfoDictionaryKey: "RadarAPIURL") as? String ?? ""
    return value.hasSuffix("/") ? String(value.dropLast()) : value
  }

  private static let tokenKey = "news_widget_token"
  private static let cacheKey = "news_widget_cache"

  /// Última lista que deu certo, para o widget não ficar vazio sem internet.
  static var cached: [Headline] {
    guard let data = UserDefaults.standard.data(forKey: cacheKey) else { return [] }
    return (try? JSONDecoder().decode([Headline].self, from: data)) ?? []
  }

  static func latest() async -> [Headline] {
    guard !baseURL.isEmpty else { return cached }
    for _ in 0..<2 {
      guard let token = await token(),
        let url = URL(string: "\(baseURL)/v1/feed?limit=3&filter=for-you")
      else { return cached }
      var request = URLRequest(url: url, timeoutInterval: 15)
      request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
      request.setValue("application/json", forHTTPHeaderField: "Accept")
      guard let (data, response) = try? await URLSession.shared.data(for: request),
        let status = (response as? HTTPURLResponse)?.statusCode
      else { return cached }
      if status == 401 {
        UserDefaults.standard.removeObject(forKey: tokenKey)
        continue
      }
      guard status == 200 else { return cached }
      let items = parse(data)
      if !items.isEmpty, let encoded = try? JSONEncoder().encode(items) {
        UserDefaults.standard.set(encoded, forKey: cacheKey)
      }
      return items.isEmpty ? cached : items
    }
    return cached
  }

  static func parse(_ data: Data) -> [Headline] {
    guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      let items = json["items"] as? [[String: Any]]
    else { return [] }
    let iso = ISO8601DateFormatter()
    iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    let plain = ISO8601DateFormatter()
    return items.compactMap { item in
      guard let id = item["id"] as? String, let title = item["title"] as? String else {
        return nil
      }
      let source = (item["sources"] as? [[String: Any]])?.first?["name"] as? String
      let publisher = (item["kicker"] as? String) ?? source ?? ""
      let raw = item["publishedAt"] as? String ?? ""
      return Headline(
        id: id, title: title, publisher: publisher,
        publishedAt: iso.date(from: raw) ?? plain.date(from: raw))
    }
  }

  private static func token() async -> String? {
    if let saved = UserDefaults.standard.string(forKey: tokenKey), !saved.isEmpty {
      return saved
    }
    guard let url = URL(string: "\(baseURL)/v1/auth/anonymous") else { return nil }
    var request = URLRequest(url: url, timeoutInterval: 15)
    request.httpMethod = "POST"
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.httpBody = try? JSONSerialization.data(withJSONObject: ["platform": "ios"])
    guard let (data, _) = try? await URLSession.shared.data(for: request),
      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      let token = json["token"] as? String
    else { return nil }
    UserDefaults.standard.set(token, forKey: tokenKey)
    return token
  }
}

struct NewsProvider: TimelineProvider {
  static let sample = [
    Headline(
      id: "exemplo", title: "As notícias de tecnologia aparecem aqui", publisher: "NewsHertz",
      publishedAt: Date())
  ]

  func placeholder(in context: Context) -> NewsEntry {
    NewsEntry(date: Date(), headlines: NewsProvider.sample)
  }

  func getSnapshot(in context: Context, completion: @escaping (NewsEntry) -> Void) {
    if context.isPreview {
      completion(NewsEntry(date: Date(), headlines: NewsProvider.sample))
      return
    }
    Task { completion(NewsEntry(date: Date(), headlines: await NewsAPI.latest())) }
  }

  func getTimeline(in context: Context, completion: @escaping (Timeline<NewsEntry>) -> Void) {
    Task {
      let entry = NewsEntry(date: Date(), headlines: await NewsAPI.latest())
      let next = Calendar.current.date(byAdding: .minute, value: 30, to: Date())!
      completion(Timeline(entries: [entry], policy: .after(next)))
    }
  }
}

// MARK: - Visual

private let lime = Color(red: 0.83, green: 1.0, blue: 0.23)
private let card = Color(red: 0.11, green: 0.11, blue: 0.12)
private let secondary = Color(white: 0.92).opacity(0.6)

private func ago(_ date: Date?) -> String {
  guard let date else { return "" }
  let minutes = max(0, Int(Date().timeIntervalSince(date) / 60))
  switch minutes {
  case ..<1: return "agora"
  case ..<60: return "há \(minutes) min"
  case ..<(60 * 24): return "há \(minutes / 60) h"
  default:
    let days = minutes / (60 * 24)
    return days == 1 ? "há 1 dia" : "há \(days) dias"
  }
}

private func meta(_ headline: Headline) -> String {
  [headline.publisher, ago(headline.publishedAt)].filter { !$0.isEmpty }.joined(separator: " · ")
}

struct NewsWidgetView: View {
  @Environment(\.widgetFamily) var family
  let entry: NewsEntry

  var body: some View {
    content
      .modifier(WidgetBackground())
  }

  @ViewBuilder
  private var content: some View {
    if entry.headlines.isEmpty {
      VStack(alignment: .leading, spacing: 6) {
        brand
        Spacer()
        Text("Abra o app para carregar as notícias")
          .font(.system(size: 13, weight: .semibold))
          .foregroundColor(secondary)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    } else if family == .systemSmall {
      small(entry.headlines[0])
    } else {
      medium
    }
  }

  private var brand: some View {
    Text("NewsHertz").font(.system(size: 12, weight: .bold)).foregroundColor(lime)
  }

  private func small(_ headline: Headline) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      brand
      Text(headline.title)
        .font(.system(size: 15, weight: .bold))
        .foregroundColor(.white)
        .lineLimit(4)
      Spacer(minLength: 0)
      Text(meta(headline)).font(.system(size: 11)).foregroundColor(secondary).lineLimit(1)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .widgetURL(headline.link)
  }

  private var medium: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack {
        brand
        Spacer()
        Text(ago(entry.headlines.first?.publishedAt)).font(.system(size: 11)).foregroundColor(
          secondary)
      }
      ForEach(entry.headlines.prefix(3)) { headline in
        Link(destination: headline.link) {
          VStack(alignment: .leading, spacing: 1) {
            Text(headline.title)
              .font(.system(size: 13, weight: .semibold))
              .foregroundColor(.white)
              .lineLimit(2)
            Text(meta(headline)).font(.system(size: 10)).foregroundColor(secondary).lineLimit(1)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
        }
      }
      Spacer(minLength: 0)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
  }
}

/// iOS 17 exige containerBackground; antes disso, fundo e margens manuais.
struct WidgetBackground: ViewModifier {
  func body(content: Content) -> some View {
    if #available(iOSApplicationExtension 17.0, *) {
      content.containerBackground(card, for: .widget)
    } else {
      content.padding(14).background(card)
    }
  }
}

struct NewsWidget: Widget {
  let kind = "NewsWidget"

  var body: some WidgetConfiguration {
    StaticConfiguration(kind: kind, provider: NewsProvider()) { entry in
      NewsWidgetView(entry: entry)
    }
    .configurationDisplayName("Notícias")
    .description("As notícias mais recentes de tecnologia.")
    .supportedFamilies([.systemSmall, .systemMedium])
  }
}

// MARK: - Sequência de leitura

// Mesmo visual dos widgets de sequência do Android. Sem App Group, o widget
// pergunta à API pela sequência do aparelho (identifierForVendor, que o app
// registra na conta ao abrir). A regra é a do app: um dia inteiro sem ler
// quebra a sequência; depois das 18 h sem leitura no dia, ela fica em risco.

struct StreakData: Codable {
  let day: String
  let streakDays: Int
  let readToday: Bool
  let scoops: Int
  let perDay: [Int]
}

struct StreakEntry: TimelineEntry {
  let date: Date
  let data: StreakData?
}

enum StreakAPI {
  private static let cacheKey = "streak_widget_cache"

  static var cached: StreakData? {
    guard let raw = UserDefaults.standard.data(forKey: cacheKey) else { return nil }
    return try? JSONDecoder().decode(StreakData.self, from: raw)
  }

  static func latest() async -> StreakData? {
    guard !NewsAPI.baseURL.isEmpty,
      let device = UIDevice.current.identifierForVendor?.uuidString,
      let url = URL(string: "\(NewsAPI.baseURL)/v1/widget/streak")
    else { return cached }
    var request = URLRequest(url: url, timeoutInterval: 15)
    request.setValue(device, forHTTPHeaderField: "X-Widget-Device")
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    guard let (data, response) = try? await URLSession.shared.data(for: request),
      let status = (response as? HTTPURLResponse)?.statusCode
    else { return cached }
    if status == 404 {
      // Aparelho sem conta ligada (app nunca aberto, conta excluída): pede para abrir o app.
      UserDefaults.standard.removeObject(forKey: cacheKey)
      return nil
    }
    guard status == 200, let streak = try? JSONDecoder().decode(StreakData.self, from: data)
    else { return cached }
    UserDefaults.standard.set(data, forKey: cacheKey)
    return streak
  }
}

/// O que mostrar agora, deduzido do último retrato (a virada do dia não
/// depende da rede).
struct StreakView {
  let days: Int
  let readToday: Bool
  let atRisk: Bool
  let broken: Bool
  let week: [Bool]
  let todayIndex: Int
  let scoops: Int

  init(_ data: StreakData, now: Date = Date()) {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .current
    let format = DateFormatter()
    format.calendar = calendar
    format.locale = Locale(identifier: "en_US_POSIX")
    format.dateFormat = "yyyy-MM-dd"
    let today = calendar.startOfDay(for: now)
    let saved = format.date(from: data.day).map { calendar.startOfDay(for: $0) } ?? today
    let gap = max(0, calendar.dateComponents([.day], from: saved, to: today).day ?? 0)
    todayIndex = (calendar.component(.weekday, from: now) + 5) % 7
    let sameWeek = calendar.isDate(saved, equalTo: today, toGranularity: .weekOfYear)
    week = (0..<7).map { i in sameWeek && i < data.perDay.count && data.perDay[i] > 0 }
    scoops = sameWeek ? data.scoops : 0
    readToday = gap == 0 && data.readToday
    // Dois dias depois do retrato, sem ler ontem nem hoje: a sequência acabou.
    broken = gap >= 2 || (gap == 1 && !data.readToday)
    days = broken ? 0 : data.streakDays
    atRisk = !broken && !readToday && days > 0 && calendar.component(.hour, from: now) >= 18
  }
}

struct StreakProvider: TimelineProvider {
  static let sample = StreakData(
    day: "", streakDays: 7, readToday: true, scoops: 3, perDay: [1, 2, 1, 3, 1, 0, 0])

  func placeholder(in context: Context) -> StreakEntry {
    StreakEntry(date: Date(), data: StreakProvider.sample)
  }

  func getSnapshot(in context: Context, completion: @escaping (StreakEntry) -> Void) {
    if context.isPreview {
      completion(StreakEntry(date: Date(), data: StreakProvider.sample))
      return
    }
    Task { completion(StreakEntry(date: Date(), data: await StreakAPI.latest())) }
  }

  func getTimeline(in context: Context, completion: @escaping (Timeline<StreakEntry>) -> Void) {
    Task {
      let data = await StreakAPI.latest()
      let now = Date()
      let calendar = Calendar.current
      // Entradas extras às 18 h (risco) e à meia-noite (virada), mesmo sem rede.
      var dates = [now]
      if let six = calendar.date(bySettingHour: 18, minute: 0, second: 0, of: now), six > now {
        dates.append(six)
      }
      if let midnight = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) {
        dates.append(midnight)
      }
      let entries = dates.map { StreakEntry(date: $0, data: data) }
      let next = calendar.date(byAdding: .minute, value: 60, to: now)!
      completion(Timeline(entries: entries, policy: .after(min(next, dates.last!))))
    }
  }
}

private let amber = Color(red: 1.0, green: 0.62, blue: 0.04)
private let dotOff = Color(red: 0.22, green: 0.22, blue: 0.23)
private let letters = ["S", "T", "Q", "Q", "S", "S", "D"]

struct StreakWidgetView: View {
  @Environment(\.widgetFamily) var family
  let entry: StreakEntry

  var body: some View {
    content
      .modifier(WidgetBackground())
  }

  @ViewBuilder
  private var content: some View {
    if let data = entry.data {
      let view = StreakView(data, now: entry.date)
      if family == .systemSmall { small(view) } else { medium(view) }
    } else {
      VStack(alignment: .leading, spacing: 6) {
        label
        Spacer()
        Text("Abra o app e leia uma matéria para começar sua sequência")
          .font(.system(size: 13, weight: .semibold))
          .foregroundColor(secondary)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
  }

  private var label: some View {
    HStack(spacing: 4) {
      Image(systemName: "flame.fill").font(.system(size: 11, weight: .bold))
      Text("SEQUÊNCIA").font(.system(size: 11, weight: .bold))
    }
    .foregroundColor(lime)
  }

  private func status(_ v: StreakView) -> (String, Color) {
    if v.readToday { return ("Leitura de hoje feita", lime) }
    if v.atRisk { return ("Leia hoje para não perder", amber) }
    if v.days == 0 { return ("Leia uma matéria para começar", secondary) }
    return ("Falta a leitura de hoje", secondary)
  }

  private func number(_ v: StreakView, size: CGFloat) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 4) {
      Text("\(v.days)").font(.system(size: size, weight: .heavy)).foregroundColor(
        v.atRisk ? amber : lime)
      Text(v.days == 1 ? "dia" : "dias").font(.system(size: 13, weight: .semibold))
        .foregroundColor(secondary)
    }
  }

  private func dot(_ v: StreakView, _ i: Int) -> some View {
    let on = v.week[i]
    let today = i == v.todayIndex
    return Capsule()
      .fill(on ? lime : (today ? Color.clear : dotOff))
      .overlay(Capsule().stroke(today && !on ? (v.atRisk ? amber : lime) : Color.clear, lineWidth: 1.5))
      .frame(height: 8)
  }

  private func small(_ v: StreakView) -> some View {
    let (text, color) = status(v)
    return VStack(alignment: .leading, spacing: 8) {
      label
      Spacer(minLength: 0)
      number(v, size: 42)
      HStack(spacing: 4) { ForEach(0..<7, id: \.self) { dot(v, $0) } }
      Text(text).font(.system(size: 11, weight: .semibold)).foregroundColor(color).lineLimit(2)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
  }

  private func medium(_ v: StreakView) -> some View {
    let (text, color) = status(v)
    let readDays = v.week.filter { $0 }.count
    return VStack(alignment: .leading, spacing: 10) {
      HStack {
        label
        Spacer()
        Text(text).font(.system(size: 11, weight: .semibold)).foregroundColor(color).lineLimit(1)
      }
      number(v, size: 38)
      HStack(spacing: 0) {
        ForEach(0..<7, id: \.self) { i in
          let on = v.week[i]
          let today = i == v.todayIndex
          VStack(spacing: 5) {
            Circle()
              .fill(on ? lime : (today ? Color.clear : dotOff))
              .overlay(Circle().stroke(today && !on ? (v.atRisk ? amber : lime) : Color.clear, lineWidth: 2))
              .frame(width: 20, height: 20)
            Text(letters[i]).font(.system(size: 10, weight: today ? .bold : .regular))
              .foregroundColor(today ? .white : secondary)
          }
          .frame(maxWidth: .infinity)
        }
      }
      Text("\(readDays) de 7 dias · \(v.scoops) \(v.scoops == 1 ? "furo" : "furos")")
        .font(.system(size: 11)).foregroundColor(secondary)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
  }
}

struct StreakWidget: Widget {
  let kind = "StreakWidget"

  var body: some WidgetConfiguration {
    StaticConfiguration(kind: kind, provider: StreakProvider()) { entry in
      StreakWidgetView(entry: entry)
    }
    .configurationDisplayName("Sequência de leitura")
    .description("Seus dias seguidos lendo e a semana dia a dia.")
    .supportedFamilies([.systemSmall, .systemMedium])
  }
}

@main
struct NewsWidgetBundle: WidgetBundle {
  var body: some Widget {
    NewsWidget()
    StreakWidget()
  }
}
