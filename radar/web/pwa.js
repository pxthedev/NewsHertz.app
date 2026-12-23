// O que deixa o PWA com cara de app instalado: abertura, gestos, convite para
// instalar no iPhone e service worker (uso offline e notificações).
(function () {
  'use strict';

  var ua = navigator.userAgent;
  var ios = /iPad|iPhone|iPod/.test(ua) ||
    (navigator.platform === 'MacIntel' && navigator.maxTouchPoints > 1);
  var installed = navigator.standalone === true ||
    matchMedia('(display-mode: standalone)').matches;

  // A abertura some quando o Flutter desenha o primeiro quadro.
  window.addEventListener('flutter-first-frame', function () {
    var splash = document.getElementById('splash');
    if (splash) {
      splash.classList.add('done');
      setTimeout(function () { splash.remove(); }, 300);
    }
    if (ios && !installed) invite();
  }, { once: true });

  // O Flutter troca a tag viewport pela dele, sem viewport-fit=cover. Sem isso o
  // iPhone não deixa o app ocupar as áreas do notch e da barra inferior.
  function cover() {
    var meta = document.querySelector('meta[name="viewport"]');
    if (meta && meta.content.indexOf('viewport-fit') < 0) {
      meta.content += ', viewport-fit=cover';
    }
  }
  new MutationObserver(cover).observe(document.head, { childList: true });

  // Pinça não dá zoom na página, como num app.
  document.addEventListener('gesturestart', function (e) { e.preventDefault(); });

  // O Safari tem o próprio "voltar" ao arrastar da borda, que brigaria com o
  // gesto de voltar do app e animaria a tela duas vezes. O app usa eventos de
  // ponteiro, que continuam chegando.
  if (ios && installed) {
    document.addEventListener('touchstart', function (e) {
      var x = e.touches[0].clientX;
      if (e.touches.length === 1 && e.cancelable &&
          (x < 24 || x > window.innerWidth - 24)) {
        e.preventDefault();
      }
    }, { passive: false, capture: true });
  }

  function invite() {
    var key = 'nh-install-later';
    var card = document.getElementById('install');
    try {
      if (Number(localStorage.getItem(key) || 0) > Date.now()) return;
    } catch (_) { /* Sem armazenamento: convida de novo na próxima visita. */ }
    card.hidden = false;
    document.getElementById('install-later').addEventListener('click', function () {
      card.hidden = true;
      try {
        localStorage.setItem(key, String(Date.now() + 7 * 24 * 3600 * 1000));
      } catch (_) { /* idem */ }
    });
  }

  if ('serviceWorker' in navigator) {
    // Substitui o flutter_service_worker.js antigo, que usa o mesmo escopo.
    navigator.serviceWorker.register('sw.js', { updateViaCache: 'none' })
      .catch(function (e) { console.warn('[pwa] service worker:', e); });
  }
})();
