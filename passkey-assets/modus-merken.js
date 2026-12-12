// Merkt sich den Hell-/Dunkel-Modus über den Seitenwechsel hinweg.
//
// WARUM (12.12.2026): Der Umschalter ist eine reine CSS-Checkbox
// (:has()). Ein Sprachwechsel ist ein NEUER Seitenaufruf - die Checkbox
// startete wieder im Systemzustand: wer "hell" gewählt hatte, bekam
// nach dem Wechsel wieder "dunkel", obwohl der Knopf "hell" zeigte.
//
// Jetzt: die Auswahl liegt im localStorage und wird beim Laden der
// Seite wiederhergestellt (direkt hinter dem Schalter eingebunden, damit
// nichts aufblitzt). Die Gestaltung bleibt CSS - dieses Skript rührt
// das Theme nicht an, es stellt nur den Zustand der Checkbox her.
(function () {
  var schalter = document.getElementById("modus-umschalter");
  if (!schalter) return;
  var merker = "thestia-modus";
  try {
    var gemerkt = window.localStorage.getItem(merker);
    if (gemerkt === "an" || gemerkt === "aus") {
      schalter.checked = gemerkt === "an";
    }
    schalter.addEventListener("change", function () {
      try {
        window.localStorage.setItem(merker, schalter.checked ? "an" : "aus");
      } catch (e) {
        /* privater Modus ohne Speicher: dann bleibt es beim System */
      }
    });
  } catch (e) {
    /* kein localStorage verfügbar: dann folgt die Seite dem System */
  }
})();
