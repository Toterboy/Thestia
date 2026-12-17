// Fallback im Browser: der Code aus dem Link wird an den "In der App
// öffnen"-Knopf angehängt. Ohne Code ist der Link verbraucht.
(function () {
  var knopf = document.getElementById("app-knopf");
  var hinweis = document.getElementById("ohne-code-hinweis");
  if (!knopf) return;
  var code = new URLSearchParams(window.location.search).get("code");
  if (code) {
    knopf.setAttribute(
      "href",
      "thestia://reset-password?code=" + encodeURIComponent(code),
    );
    return;
  }
  knopf.hidden = true;
  if (hinweis) hinweis.hidden = false;
})();
