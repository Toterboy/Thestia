// Merkt sich den Hell-/Dunkel-Modus über den Seitenwechsel hinweg
// (localStorage). Das Skript stellt nur den Zustand der Checkbox her.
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
