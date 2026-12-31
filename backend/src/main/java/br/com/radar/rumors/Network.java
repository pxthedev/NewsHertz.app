package br.com.radar.rumors;

/** Rede social de onde o rumor veio. O começo do id do rumor diz qual é. */
enum Network {
  X("X", "x-", "https://x.com/"),
  BLUESKY("Bluesky", "bs-", "https://bsky.app/profile/");

  final String label;
  final String prefix;
  private final String profiles;

  Network(String label, String prefix, String profiles) {
    this.label = label;
    this.prefix = prefix;
    this.profiles = profiles;
  }

  static Network of(String rumorId) {
    return rumorId.startsWith(BLUESKY.prefix) ? BLUESKY : X;
  }

  String profile(String username) {
    return profiles + username;
  }
}
