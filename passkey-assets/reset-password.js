// Passwort-Reset-Fallback (C2, 12.12.2026): Die Recovery-Mail verlinkt
// auf https://thestia.de/reset-password?code=... - normalerweise oeffnet
// der verifizierte App-Link direkt die App. Landet die URL im Browser,
// haengt dieses Skript den Code an den "In der App oeffnen"-Knopf, damit
// die App den Code uebernehmen kann. Ohne Code ist der Link verbraucht
// (Einmal-Code) - dann verschwindet der Knopf und der Hinweis erscheint.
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
