// Runs before the app starts. On phones the screen has up to three device
// pixels per CSS pixel; the app is drawn with at most two.
(function () {
  var real = window.devicePixelRatio || 1;
  if (real > 2 && /iPhone|iPad|iPod/.test(navigator.userAgent)) {
    Object.defineProperty(window, 'devicePixelRatio', { get: function () { return 2; } });
  }
})();
