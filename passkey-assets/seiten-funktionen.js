    // ENTHÜLL-ANIMATION (02.12.2026): Abschnitte erscheinen beim
    // Hineinscrollen. Versteckt wird NUR, wenn die Seite "js-anim"
    // gesetzt hat (Kopf-Skript: IntersectionObserver vorhanden UND
    // Bewegung nicht abgeschaltet) - ohne JavaScript oder mit
    // abgeschalteter Bewegung sieht der Nutzer sofort alles.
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

    // LICHTBOX (02.12.2026, Betreiber: "Auf der Website soll man die
    // Screenshots groß machen können, damit man die genauer sehen
    // kann"). Pfeile, Pfeiltasten, ESC (vom <dialog>), Zoom per Klick
    // auf das Bild und der Fokus zurück auf die Ausgangskachel.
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
          // DER TRENNER (02.12.2026): textContent klebt Titel und
          // Zeile aneinander ("SubstanzPersönlichkeit") - der Titel
          // steht im <strong>, davor gehört ein Bindestrich.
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
      // Klick auf den dunklen Rand schließt - auf das Bild selbst
      // vergrößert es (das Bild liegt im Zentrum, der Rand ist der
      // Rahmen).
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

    // Zustellung an die App: webview_flutter (Captcha.postMessage) ODER
    // flutter_inappwebview (callHandler). Ohne Channel (Browser-Test) wird
    // das Ergebnis im DOM angezeigt statt einer ReferenceError zu werfen.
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
        // NIE das Token anzeigen (NUTZERWUNSCH 01.11.2026: "der gruene
        // lange Code, der eigentlich versteckt werden sollte").
        //
        // Das Token ist ein Einmal-Nachweis fuer den Server - ihn
        // offenzulegen bringt niemandem etwas und sieht wie ein Fehler
        // aus. Im Browser gibt es keinen App-Kanal, also steht hier ein
        // neutraler Text. Die FEHLERCODE bleiben sichtbar: die sind
        // das eigentliche Diagnose-Material ("invalid-domain",
        // "network-error", ...).
        var istFehler = message && message.indexOf('ERROR:') === 0;
        out.textContent = istFehler ? message : 'Sicherheitscheck abgeschlossen.';
      }
      // Sichtbarer Hinweis im Fehlerfall (SCRIPT_NOT_LOADED /
      // CAPTCHA_ERROR). Ohne ihn bleibt nur die leere Karte.
      if (message && message.indexOf('ERROR:') === 0) {
        var err = document.getElementById('captcha-error');
        if (err) err.style.display = 'block';
      }
    }

    function onSuccess(token) {
      sendToApp(token);
    }
    // FEHLERCODE MITGEBEN (24.10.2026).
    //
    // Bisher wurde der Code verworfen und immer nur "CAPTCHA_ERROR"
    // gemeldet. Turnstile liefert aber einen sprechenden Code:
    // "invalid-domain", "invalid-sitekey", "network-error",
    // "timeout-or-duplicate", "unsupported-browser", "unknown-error".
    // Ohne den Code laesst sich nicht unterscheiden, ob der Fehler an
    // der Domain-Bindung, am Netz oder am Browser liegt - und genau
    // diese Information fehlte beim Debuggen im WebView.
    //
    // 110200 ist "Domain not authorized": Der Sitekey kennt nur
    // auth.thestia.de. Deshalb bekommen andere Hostnamen (z. B. die
    // Wurzel-Domain) gar kein Widget - dort steht die Landing-Seite.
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

    // NUR auf auth.thestia.de wird Turnstile geladen. Auf der
    // Landing-Seite gibt es damit keinen einzigen externen Request -
    // die Seite ist komplett statisch.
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
        // Sicherheitsnetz: api.js kann bei langsamer Verbindung trotz
        // defer noch nicht ausgefuehrt sein - bis zu 12 s warten, erst
        // dann den Fehler melden.
        var attempts = 0;
        function tryRender() {
          if (typeof turnstile !== 'undefined') {
            turnstile.render(el, {
              sitekey: el.getAttribute('data-sitekey'),
              callback: onSuccess,
              'error-callback': onError,
              'expired-callback': onExpired,
              // Die beiden weiteren Callbacks liefern eigene Codes - ohne
              // sie waere ein "timeout" nicht von einem "unsupported" zu
              // unterscheiden.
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
