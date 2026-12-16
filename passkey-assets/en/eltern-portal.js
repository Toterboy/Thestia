(function () {
  "use strict";

  var FN_URL = "https://jftuigjbmmuvrckbchqo.supabase.co/functions/v1/guardian-consent";

  var params = new URLSearchParams(window.location.search);
  var token = params.get("token") || "";

  // OWASP-Check (16.12.2026): der Mail-Token wird EINMAL gegen ein
  // HttpOnly-Cookie getauscht (action "exchange"). Danach steht er
  // nicht mehr in der URL (replaceState) und in keinem Link - genau
  // das war der Hauptbefund des Checks (Token in der URL, Leak ueber
  // History/Screenshots). Scheitert der Tausch (z.B. Cookies
  // blockiert), laeuft alles wie bisher mit dem Token weiter: die
  // Aktionen akzeptieren beides.
  var sprachKnopf = document.querySelector(".sprach-knopf");
  var sprachGrund = sprachKnopf ? sprachKnopf.getAttribute("href") : "";

  function sprachLinkSetzen() {
    if (sprachKnopf && token) {
      sprachKnopf.setAttribute(
        "href",
        sprachGrund + "?token=" + encodeURIComponent(token),
      );
    }
  }
  sprachLinkSetzen();

  if (token) {
    fetch(FN_URL, {
      method: "POST",
      credentials: "include",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ action: "exchange", token: token })
    }).then(function (r) {
      if (!r.ok) return;
      // GETAUSCHT: der Token verschwindet aus der URL und aus den
      // Links - das Cookie traegt die Berechtigung ab jetzt.
      token = "";
      if (sprachKnopf) sprachKnopf.setAttribute("href", sprachGrund);
      window.history.replaceState(null, "", window.location.pathname);
    }).catch(function () {
      // Ohne Tausch bleibt der Token wie bisher in Nutzung.
    });
  }

  var elLaden = document.getElementById("laden");
  var elFehler = document.getElementById("fehler");
  var elBestaetigen = document.getElementById("bereich-bestaetigen");
  var elEinstellen = document.getElementById("bereich-einstellen");
  var elErledigt = document.getElementById("bereich-erledigt");
  var elTextErledigt = document.getElementById("text-erledigt");

  function zeigen(el, sichtbar) {
    el.hidden = !sichtbar;
  }

  function fehler(text) {
    elLaden.hidden = true;
    elFehler.textContent = text;
    elFehler.hidden = false;
  }

  function ruf(action, extra) {
    var body = { action: action, token: token };
    if (extra) {
      for (var k in extra) {
        if (Object.prototype.hasOwnProperty.call(extra, k)) body[k] = extra[k];
      }
    }
    return fetch(FN_URL, {
      method: "POST",
      credentials: "include",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify(body)
    }).then(function (r) { return r.json(); });
  }

  function minuten(zeit) {
    if (!zeit) return null;
    var teile = zeit.split(":");
    var h = parseInt(teile[0], 10);
    var m = parseInt(teile[1], 10);
    if (isNaN(h) || isNaN(m)) return null;
    return h * 60 + m;
  }

  function zeitText(min) {
    if (min === null || min === undefined) return "";
    var h = Math.floor(min / 60);
    var m = min % 60;
    return (h < 10 ? "0" : "") + h + ":" + (m < 10 ? "0" : "") + m;
  }

  if (!token || token.length < 16) {
    fehler("This link is incomplete. Please use the link from the email " +
           "we sent you.");
    return;
  }

  // Stand laden
  ruf("status").then(function (data) {
    elLaden.hidden = true;
    if (!data || data.ok !== true) {
      fehler("This link is no longer valid. The link is valid for 24 hours " +
             "- please request a new email in the app.");
      return;
    }
    if (data.status === "pending") {
      zeigen(elBestaetigen, true);
      return;
    }
    if (data.status !== "active") {
      elTextErledigt.textContent =
        "The consent is no longer active. In the app your child can " +
        "submit a new request.";
      zeigen(elErledigt, true);
      return;
    }

    // Bestehende Einstellungen uebernehmen
    document.getElementById("notify-enabled").value =
      data.notifyEnabled ? "true" : "false";
    document.getElementById("notify-frequency").value =
      data.notifyFrequency || "weekly";
    document.getElementById("usage-enabled").value =
      data.usageLimitEnabled ? "true" : "false";
    document.getElementById("usage-start").value =
      zeitText(data.usageStartMin);
    document.getElementById("usage-end").value =
      zeitText(data.usageEndMin);
    zeigen(elEinstellen, true);
  }).catch(function () {
    fehler("The page could not reach the server. Please try " +
           "again later.");
  });

  document.getElementById("knopf-bestaetigen").addEventListener("click", function () {
    var knopf = this;
    knopf.disabled = true;
    ruf("confirm").then(function (data) {
      if (data && data.ok === true) {
        elBestaetigen.hidden = true;
        elTextErledigt.textContent =
          "Thank you. The consent is active - you can adjust the " +
          "settings below at any time.";
        zeigen(elErledigt, true);
        ruf("status").then(function (st) {
          if (st && st.ok === true) {
            document.getElementById("notify-enabled").value =
              st.notifyEnabled ? "true" : "false";
            document.getElementById("notify-frequency").value =
              st.notifyFrequency || "weekly";
            zeigen(elEinstellen, true);
          }
        });
      } else {
        elFehler.textContent =
          "The confirmation did not work. The link may have expired " +
          "- please request a new email in the app.";
        elFehler.hidden = false;
        knopf.disabled = false;
      }
    }).catch(function () {
      fehler("The server is currently not reachable.");
      knopf.disabled = false;
    });
  });

  document.getElementById("knopf-speichern").addEventListener("click", function () {
    var knopf = this;
    knopf.disabled = true;
    var pinFeld = document.getElementById("pin");
    var pin = pinFeld.value.trim();
    var nutzungAn = document.getElementById("usage-enabled").value === "true";
    var args = {
      notifyEnabled: document.getElementById("notify-enabled").value === "true",
      notifyFrequency: document.getElementById("notify-frequency").value,
      usageLimitEnabled: nutzungAn,
      usageStartMin: minuten(document.getElementById("usage-start").value),
      usageEndMin: minuten(document.getElementById("usage-end").value)
    };
    if (nutzungAn) {
      if (!/^[0-9]{4}$/.test(pin)) {
        elFehler.textContent =
          "Limited usage time requires a PIN of exactly four " +
          "digits.";
        elFehler.hidden = false;
        knopf.disabled = false;
        return;
      }
      args.pin = pin;
    }
    ruf("settings", args).then(function (data) {
      knopf.disabled = false;
      if (data && data.ok === true) {
        elFehler.textContent = "Saved.";
        elFehler.className = "status ok";
        elFehler.hidden = false;
        pinFeld.value = "";
      } else {
        elFehler.className = "status fehler";
        elFehler.textContent =
          "Saving did not work" +
          (data && data.error ? " (" + data.error + ")" : "") + ".";
        elFehler.hidden = false;
      }
    }).catch(function () {
      knopf.disabled = false;
      fehler("The server is currently not reachable.");
    });
  });

  document.getElementById("knopf-widerrufen").addEventListener("click", function () {
    if (!window.confirm(
      "Really revoke the consent? The supervision ends immediately.")) {
      return;
    }
    var knopf = this;
    knopf.disabled = true;
    ruf("revoke").then(function (data) {
      if (data && data.ok === true) {
        elEinstellen.hidden = true;
        elTextErledigt.textContent =
          "The consent has been revoked. There will be no more " +
          "notifications from now on.";
        zeigen(elErledigt, true);
      } else {
        elFehler.className = "status fehler";
        elFehler.textContent = "Revoking did not work.";
        elFehler.hidden = false;
        knopf.disabled = false;
      }
    }).catch(function () {
      knopf.disabled = false;
      fehler("The server is currently not reachable.");
    });
  });
})();
