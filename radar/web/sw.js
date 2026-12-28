// Service worker do PWA: abre o app sem internet e recebe as notificações.
//
// Os arquivos do Flutter não têm hash no nome, então a rede vem sempre primeiro
// (o servidor responde 304 quando nada mudou) e o cache só entra sem conexão.
// Assim o app nunca mistura arquivos de duas versões.
'use strict';

const SHELL = 'nh-shell-v1';
const FONTS = 'nh-fonts-v1';
const scope = new URL(self.registration.scope);

self.addEventListener('install', () => self.skipWaiting());

self.addEventListener('activate', (event) => {
  event.waitUntil((async () => {
    for (const key of await caches.keys()) {
      if (key !== SHELL && key !== FONTS) await caches.delete(key);
    }
    await self.clients.claim();
  })());
});

self.addEventListener('fetch', (event) => {
  const request = event.request;
  if (request.method !== 'GET' || request.headers.has('range')) return;
  const url = new URL(request.url);
  if (url.hostname === 'fonts.gstatic.com') {
    // Endereços versionados: uma vez baixada, a fonte não muda.
    event.respondWith(cacheFirst(request));
    return;
  }
  // Só os arquivos do app; a API (/v1/...) nunca passa pelo cache.
  if (url.origin !== scope.origin || !url.pathname.startsWith(scope.pathname)) return;
  if (url.pathname.endsWith('/version.json')) return;
  event.respondWith(networkFirst(event, request));
});

async function cacheFirst(request) {
  const cache = await caches.open(FONTS);
  const hit = await cache.match(request);
  if (hit) return hit;
  const response = await fetch(request);
  if (response.ok) await cache.put(request, response.clone());
  return response;
}

async function networkFirst(event, request) {
  // A página é uma só: login (?code=) e notificação (?materia=, ?abrir=) não viram
  // entradas próprias no cache.
  const key = request.mode === 'navigate' ? scope.href : request;
  const cache = await caches.open(SHELL);
  try {
    const response = await fetch(request);
    if (response.ok && !response.redirected) {
      event.waitUntil(cache.put(key, response.clone()));
    }
    return response;
  } catch (error) {
    const hit = await cache.match(key);
    if (hit) return hit;
    throw error;
  }
}

self.addEventListener('push', (event) => {
  let data = {};
  try {
    data = event.data ? event.data.json() : {};
  } catch (_) { /* Mensagem ilegível: mostra o aviso genérico. */ }
  // O iOS cancela a inscrição de quem recebe push e não mostra notificação.
  event.waitUntil(self.registration.showNotification(data.title || 'NewsHertz', {
    body: data.body || 'Tem notícia nova nos seus tópicos.',
    icon: 'icons/Icon-192.png',
    tag: data.tag || data.articleId || 'news',
    data: { articleId: data.articleId || null, target: targetOf(data) },
  }));
});

// Tela que o aviso abre, no formato dos deep links do app sem o radar://.
function targetOf(data) {
  if (data.articleId) return null;
  if (data.postId) return 'comunidade/publicacao/' + data.postId;
  if (data.userId) return 'comunidade/perfil/' + data.userId;
  if (data.open === 'briefing') return 'briefing';
  // Resumo de vários avisos da Comunidade.
  return String(data.tag || '').startsWith('community-') ? 'alertas' : null;
}

self.addEventListener('notificationclick', (event) => {
  event.notification.close();
  const { articleId: id, target: screen } = event.notification.data || {};
  event.waitUntil((async () => {
    const windows = await self.clients.matchAll({ type: 'window', includeUncontrolled: true });
    const open = windows.find((client) => client.url.startsWith(scope.href));
    if (open) {
      await open.focus();
      if (id) open.postMessage({ type: 'open-article', articleId: id });
      else if (screen) open.postMessage({ type: 'open-target', target: screen });
      return;
    }
    const target = new URL(scope.href);
    if (id) target.searchParams.set('materia', id);
    else if (screen) target.searchParams.set('abrir', screen);
    await self.clients.openWindow(target.href);
  })());
});
