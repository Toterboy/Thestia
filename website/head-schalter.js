    (function () {
      var host = (location.hostname || '').toLowerCase();
      var istCaptchaHost = host === 'auth.thestia.de';
      // Testschalter ?ansicht=captcha|landing zum Prüfen auf localhost -
      // nur dort erlaubt; auf der öffentlichen Seite gilt allein der Host.
      var istLokal = host === 'localhost' || host === '127.0.0.1' ||
        host === '::1' || host === '[::1]';
      if (istLokal) {
        var ansicht = '';
        try {
          ansicht = (new URLSearchParams(location.search).get('ansicht') || '').toLowerCase();
        } catch (e) { /* alter Browser */ }
        if (ansicht === 'captcha') istCaptchaHost = true;
        if (ansicht === 'landing') istCaptchaHost = false;
      }
      document.documentElement.className = istCaptchaHost
        ? 'captcha-host'
        : 'landing-host';
      // Nur bei IntersectionObserver UND ungehinderter Bewegung startet
      // die Seite mit verborgenen .anim-Bereichen (Stylesheet: .js-anim).
      try {
        if ('IntersectionObserver' in window &&
            !window.matchMedia('(prefers-reduced-motion: reduce)').matches) {
          document.documentElement.className += ' js-anim';
        }
      } catch (e) { /* ohne Animation ansehen */ }
    })();
