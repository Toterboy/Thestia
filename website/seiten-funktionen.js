    // Enthüll-Animation: .anim-Abschnitte werden beim Hineinscrollen
    // eingeblendet (ohne JavaScript sieht der Nutzer sofort alles).
    (function () {
      if (document.documentElement.className.indexOf('js-anim') < 0) return;
      var ziele = document.querySelectorAll('.anim');
      if (!ziele.length) return;
      function allesSichtbar() {
        for (var i = 0; i < ziele.length; i++) {
          ziele[i].classList.add('sichtbar');
        }
      }
      if (!('IntersectionObserver' in window)) { allesSichtbar(); return; }
      var beobachter = new IntersectionObserver(function (eintraege) {
        for (var i = 0; i < eintraege.length; i++) {
          if (eintraege[i].isIntersecting) {
            eintraege[i].target.classList.add('sichtbar');
            beobachter.unobserve(eintraege[i].target);
          }
        }
      }, { rootMargin: '0px 0px -6% 0px', threshold: 0.06 });
      for (var j = 0; j < ziele.length; j++) beobachter.observe(ziele[j]);
    })();

    // Lichtbox für die Screenshots: Pfeile, Pfeiltasten, ESC, Zoom per
    // Klick auf das Bild und der Fokus zurück auf die Ausgangskachel.
    (function () {
      var kasten = document.getElementById('lichtbox');
      if (!kasten || typeof kasten.showModal !== 'function') return;
      var bild = document.getElementById('lichtbox-bild');
      var text = document.getElementById('lichtbox-text');
      var zu = document.getElementById('lichtbox-zu');
      var zurueck = document.getElementById('lichtbox-zurueck');
      var vor = document.getElementById('lichtbox-vor');
      var knoepfe = document.querySelectorAll('.bild-knopf');
      if (!bild || !knoepfe.length) return;
      var aktuell = -1;

      function zeige(nr) {
        aktuell = (nr + knoepfe.length) % knoepfe.length;
        var knopf = knoepfe[aktuell];
        var rasterBild = knopf.querySelector('img');
        bild.classList.remove('gezoomt');
        bild.setAttribute('src', knopf.getAttribute('data-gross') || '');
        if (rasterBild) {
          bild.setAttribute('alt', rasterBild.getAttribute('alt') || '');
        }
        var fig = knopf.closest('figure');
        var cap = fig ? fig.querySelector('figcaption') : null;
        if (text && cap) {
          // DER TRENNER (02.12.2026): zwischen Titel und Zeile gehört
          // ein Bindestrich.
          var starker = cap.querySelector('strong');
          if (starker && cap.textContent.indexOf(starker.textContent) === 0) {
            text.textContent = starker.textContent + ' - ' +
              cap.textContent.substring(starker.textContent.length);
          } else {
            text.textContent = cap.textContent;
          }
        }
      }
      function oeffne(nr) {
        zeige(nr);
        kasten.showModal();
        // Scroll-Sperre der Seite (siehe CSS .lichtbox-offen).
        document.documentElement.classList.add('lichtbox-offen');
      }

      for (var i = 0; i < knoepfe.length; i++) {
        (function (nr) {
          knoepfe[nr].addEventListener('click', function () { oeffne(nr); });
        })(i);
      }
      if (zu) zu.addEventListener('click', function () { kasten.close(); });
      if (zurueck) {
        zurueck.addEventListener('click', function () { zeige(aktuell - 1); });
      }
      if (vor) {
        vor.addEventListener('click', function () { zeige(aktuell + 1); });
      }
      // Klick auf den dunklen Rand schließt, Klick auf das Bild zoomt.
      kasten.addEventListener('click', function (ev) {
        var ziel = ev.target;
        if (ziel === kasten ||
            (ziel.classList && ziel.classList.contains('lichtbox-rahmen'))) {
          kasten.close();
        }
      });
      kasten.addEventListener('keydown', function (ev) {
        if (ev.key === 'ArrowLeft') { zeige(aktuell - 1); }
        if (ev.key === 'ArrowRight') { zeige(aktuell + 1); }
      });
      bild.addEventListener('click', function () {
        bild.classList.toggle('gezoomt');
      });
      kasten.addEventListener('close', function () {
        document.documentElement.classList.remove('lichtbox-offen');
        if (aktuell >= 0 && knoepfe[aktuell]) knoepfe[aktuell].focus();
      });
    })();

    // Zustellung an die App; ohne Channel (Browser-Test) erfolgt die
    // Anzeige im DOM.
    function sendToApp(message) {
      try {
        if (window.Captcha && typeof window.Captcha.postMessage === 'function') {
          window.Captcha.postMessage(message);
          return;
        }
      } catch (e) { /* weiter mit nächster Variante */ }
      try {
        if (window.flutter_inappwebview &&
            typeof window.flutter_inappwebview.callHandler === 'function') {
          window.flutter_inappwebview.callHandler('Captcha', message);
          return;
        }
      } catch (e) { /* weiter mit Fallback */ }
      var out = document.getElementById('debug-output');
      if (out) {
        out.style.display = 'block';
        // Nie das Token anzeigen - im Fehlerfall bleiben die
        // Fehlercodes sichtbar.
        var istFehler = message && message.indexOf('ERROR:') === 0;
        out.textContent = istFehler ? message : 'Sicherheitscheck abgeschlossen.';
      }
      // Sichtbarer Hinweis im Fehlerfall (SCRIPT_NOT_LOADED /
      // CAPTCHA_ERROR).
      if (message && message.indexOf('ERROR:') === 0) {
        var err = document.getElementById('captcha-error');
        if (err) err.style.display = 'block';
      }
    }

    function onSuccess(token) {
      sendToApp(token);
    }
    // Der Turnstile-Fehlercode wird mitgemeldet - er grenzt den Fehler ein.
    function onError(code) {
      sendToApp('ERROR:CAPTCHA_ERROR:' + (code || 'unbekannt'));
    }
    function onUnsupported(code) {
      sendToApp('ERROR:CAPTCHA_UNSUPPORTED:' + (code || 'unbekannt'));
    }
    function onTimeout() {
      sendToApp('ERROR:CAPTCHA_TIMEOUT');
    }
    function onExpired() {
      sendToApp('ERROR:CAPTCHA_EXPIRED');
    }

    function ladeTurnstile() {
      return new Promise(function (resolve, reject) {
        var s = document.createElement('script');
        s.src = 'https://challenges.cloudflare.com/turnstile/v0/api.js?render=explicit';
        s.defer = true;
        s.onload = function () { resolve(); };
        s.onerror = function () { reject(new Error('api.js nicht geladen')); };
        document.head.appendChild(s);
      });
    }

    function starteCaptcha() {
      var el = document.getElementById('captcha-box');
      if (!el) {
        sendToApp('ERROR:SCRIPT_NOT_LOADED');
        return;
      }
      ladeTurnstile().then(function () {
        // Sicherheitsnetz: bis zu 12 s warten, bis api.js bereitsteht.
        var attempts = 0;
        function tryRender() {
          if (typeof turnstile !== 'undefined') {
            turnstile.render(el, {
              sitekey: el.getAttribute('data-sitekey'),
              callback: onSuccess,
              'error-callback': onError,
              'expired-callback': onExpired,
              // Eigene Codes für Timeout und unsupported.
              'timeout-callback': onTimeout,
              'unsupported-callback': onUnsupported
            });
          } else if (attempts < 48) {
            attempts++;
            setTimeout(tryRender, 250);
          } else {
            sendToApp('ERROR:SCRIPT_NOT_LOADED');
          }
        }
        tryRender();
      }).catch(function (e) {
        sendToApp('ERROR:SCRIPT_NOT_LOADED');
      });
    }

    if (document.documentElement.className === 'captcha-host') {
      if (document.readyState === 'loading') {
        document.addEventListener('DOMContentLoaded', starteCaptcha);
      } else {
        starteCaptcha();
      }
    }
