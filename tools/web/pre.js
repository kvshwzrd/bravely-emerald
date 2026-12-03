// userdata/ (saves, settings, logs) is kept in IndexedDB. In the iPhone app (tools/ios) the saves and settings are
// also mirrored to the app's Documents folder: the app hands them back at start (window.__nativeFiles) and takes
// changed ones through the "save" message handler.
Module.preRun = Module.preRun || [];
Module.preRun.push(function () {
  FS.mkdir('/userdata');
  FS.mount(IDBFS, {}, '/userdata');
  addRunDependency('idbfs');

  var KEEP = /^(saves\/[^\/]+|settings\.txt|[^\/]+\.cfg)$/;   // what the app mirrors: no logs
  var sent = {};                                              // path -> mtime last handed to the app
  var native = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.save;

  function mkdirs(path) {
    var parts = path.split('/'), dir = '';
    for (var i = 0; i < parts.length - 1; i++) {
      dir += '/' + parts[i];
      try { FS.mkdir(dir); } catch (e) {}
    }
  }
  function walk(dir, rel, out) {
    FS.readdir(dir).forEach(function (n) {
      if (n === '.' || n === '..') return;
      var st = FS.stat(dir + '/' + n), r = rel ? rel + '/' + n : n;
      if (FS.isDir(st.mode)) walk(dir + '/' + n, r, out); else out.push({ rel: r, mtime: st.mtime.getTime() });
    });
    return out;
  }
  function toB64(bytes) {
    var s = '';
    for (var i = 0; i < bytes.length; i += 0x8000) s += String.fromCharCode.apply(null, bytes.subarray(i, i + 0x8000));
    return btoa(s);
  }

  FS.syncfs(true, function () {
    // the app's copies win: they survive a cleared web storage
    var files = window.__nativeFiles || {};
    Object.keys(files).forEach(function (rel) {
      if (!KEEP.test(rel)) return;
      try {
        var bin = atob(files[rel]), bytes = new Uint8Array(bin.length);
        for (var i = 0; i < bin.length; i++) bytes[i] = bin.charCodeAt(i);
        mkdirs('userdata/' + rel);
        FS.writeFile('/userdata/' + rel, bytes);
        sent[rel] = FS.stat('/userdata/' + rel).mtime.getTime();
      } catch (e) { console.warn('restore ' + rel + ': ' + e); }
    });
    removeRunDependency('idbfs');
  });

  var busy = false;
  Module.syncNow = function () {
    if (native) {
      try {
        walk('/userdata', '', []).forEach(function (f) {
          if (!KEEP.test(f.rel) || sent[f.rel] === f.mtime) return;
          native.postMessage({ path: f.rel, data: toB64(FS.readFile('/userdata/' + f.rel)) });
          sent[f.rel] = f.mtime;
        });
      } catch (e) { console.warn('mirror: ' + e); }
    }
    if (busy) return;
    busy = true;
    FS.syncfs(false, function () { busy = false; });
  };
  setInterval(Module.syncNow, 3000);
  document.addEventListener('visibilitychange', Module.syncNow);
  window.addEventListener('pagehide', Module.syncNow);
});
