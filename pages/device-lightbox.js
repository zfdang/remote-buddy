(function () {
  var dialog = document.getElementById("device-lightbox");
  if (!dialog || typeof dialog.showModal !== "function") return;

  var image = document.getElementById("device-lightbox-img");
  var title = document.getElementById("device-lightbox-title");
  var closeButton = dialog.querySelector("[data-lightbox-close]");
  var lastTrigger = null;

  document.addEventListener("click", function (event) {
    var trigger = event.target.closest("[data-zoom-src]");
    if (!trigger) return;
    lastTrigger = trigger;
    var src = trigger.getAttribute("data-zoom-src");
    var caption = trigger.getAttribute("data-zoom-title") || "";
    image.src = src;
    image.alt = caption;
    title.textContent = caption;
    dialog.showModal();
  });

  if (closeButton) {
    closeButton.addEventListener("click", function () {
      dialog.close();
    });
  }

  dialog.addEventListener("click", function (event) {
    if (event.target === dialog) {
      dialog.close();
    }
  });

  dialog.addEventListener("close", function () {
    image.removeAttribute("src");
    if (lastTrigger && typeof lastTrigger.focus === "function") {
      lastTrigger.focus();
      lastTrigger = null;
    }
  });
})();
