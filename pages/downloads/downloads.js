(function () {
  var english = document.documentElement.lang === 'en';
  var tagBadge = document.getElementById('release-tag');
  var macosNavVersion = document.getElementById('macos-nav-version');
  var statusNote = document.getElementById('mirror-status');
  var cardsContainer = document.getElementById('mirror-cards');

  var winTagBadge = document.getElementById('windows-release-tag');
  var winNavVersion = document.getElementById('windows-nav-version');
  var winMeta = document.getElementById('windows-meta');
  var winActions = document.getElementById('windows-actions');

  function escapeHtml(value) {
    return String(value == null ? '' : value)
      .replace(/&/g, '&amp;')
      .replace(/</g, '&lt;')
      .replace(/>/g, '&gt;')
      .replace(/"/g, '&quot;')
      .replace(/'/g, '&#39;');
  }

  function formatBytes(bytes) {
    if (!bytes || typeof bytes !== 'number') return '';
    return (bytes / (1024 * 1024)).toFixed(1) + ' MB';
  }

  function detectPlatformHint() {
    var raw =
      (navigator.userAgentData && navigator.userAgentData.platform) ||
      navigator.platform ||
      navigator.userAgent ||
      '';
    var macHint = document.getElementById('macos-os-hint');
    var winHint = document.getElementById('windows-os-hint');
    if (/mac/i.test(raw)) {
      if (macHint) macHint.hidden = false;
    } else if (/win/i.test(raw)) {
      if (winHint) winHint.hidden = false;
    }
  }

  function loadManifest(url) {
    return fetch(url, { cache: 'no-store' }).then(function (response) {
      if (!response.ok) throw new Error('HTTP ' + response.status);
      return response.json();
    });
  }

  function renderMacPackages(manifest, websiteBaseUrl) {
    var tag = manifest && manifest.tag;
    var packages = manifest && manifest.packages;
    if (!tag || !packages || !packages.arm64 || !packages.intel) {
      throw new Error('Incomplete macOS download manifest');
    }

    if (tagBadge) {
      tagBadge.textContent = (english ? 'Latest: ' : '最新版本：') + tag;
      tagBadge.hidden = false;
    }
    if (macosNavVersion) {
      macosNavVersion.textContent = tag;
      macosNavVersion.hidden = false;
    }

    var specs = [
      {
        key: 'arm64',
        title: english ? 'Mac with Apple Silicon' : 'Apple Silicon 芯片 Mac',
        subtitle: english
          ? 'For M-series Apple Silicon Macs running macOS 14 or later. Includes the app and virtual microphone driver.'
          : '适用于 M 系列芯片（Apple Silicon）Mac，包含应用与虚拟麦克风驱动。',
        archLabel: 'arm64 · .pkg',
        recommended: true,
        badge: english ? 'M-series · Recommended' : 'M 系列 · 推荐'
      },
      {
        key: 'intel',
        title: english ? 'Mac with Intel Processor' : 'Intel 处理器 Mac',
        subtitle: english
          ? 'For Intel-based Macs running macOS 14 or later. Includes the app and virtual microphone driver.'
          : '适用于运行 macOS 14 及以上的 Intel 芯片 Mac，包含应用与虚拟麦克风驱动。',
        archLabel: 'x86_64 · .pkg'
      }
    ];

    function buildPackageCard(spec, pkg) {
      var card = document.createElement('article');
      card.className = 'download-card' +
        (spec.recommended ? ' is-recommended' : '');

      var sizeText = formatBytes(pkg.size);
      var websiteHref = (websiteBaseUrl || '') + encodeURIComponent(pkg.name);
      var badgeHtml = spec.badge ? '<span class="download-badge">' + escapeHtml(spec.badge) + '</span>' : '';

      card.innerHTML =
        '<div class="download-card-body">' +
          '<h2>' + escapeHtml(spec.title) + badgeHtml + '</h2>' +
          '<p>' + escapeHtml(spec.subtitle) + '</p>' +
          '<div class="download-meta">' +
            '<span><code>' + escapeHtml(pkg.name) + '</code></span>' +
            (sizeText ? '<span>' + escapeHtml(sizeText) + '</span>' : '') +
            '<span>' + escapeHtml(spec.archLabel) + '</span>' +
          '</div>' +
        '</div>' +
        '<div class="download-actions">' +
          '<a class="button primary" href="' + escapeHtml(websiteHref) + '" download>' +
            (english ? 'Download from Website ↓' : '从官网下载 ↓') +
          '</a>' +
        '</div>';

      return card;
    }

    cardsContainer.innerHTML = '';
    specs.forEach(function (spec) {
      var pkg = packages[spec.key];
      if (!pkg || !pkg.name) return;
      cardsContainer.appendChild(buildPackageCard(spec, pkg));
    });

    if (statusNote) statusNote.hidden = true;
  }

  function renderWindowsPackage(manifest, websiteBaseUrl) {
    var tag = manifest && manifest.tag;
    var packages = manifest && manifest.packages;
    var x64Pkg = packages && packages.x64;
    if (!tag || !x64Pkg || !x64Pkg.name) {
      throw new Error('Incomplete Windows download manifest');
    }

    if (winTagBadge) {
      winTagBadge.textContent = (english ? 'Latest: ' : '最新版本：') + tag;
      winTagBadge.hidden = false;
    }
    if (winNavVersion) {
      winNavVersion.textContent = tag;
      winNavVersion.hidden = false;
    }

    var githubHref = 'https://github.com/zfdang/remote-buddy-windows/releases';
    var x64SizeText = formatBytes(x64Pkg.size);
    if (winMeta) {
      winMeta.innerHTML =
        '<span><code>' + escapeHtml(x64Pkg.name) + '</code></span>' +
        (x64SizeText ? '<span>' + escapeHtml(x64SizeText) + '</span>' : '') +
        '<span>x64 · .zip · Windows 10 / 11</span>';
    }

    if (winActions) {
      var x64Href = (websiteBaseUrl || '') + encodeURIComponent(x64Pkg.name);
      winActions.innerHTML =
        '<a class="button primary" href="' + escapeHtml(x64Href) + '" download>' +
          (english ? 'Download from Website ↓' : '从官网下载 ↓') +
        '</a>' +
        '<a class="button secondary" href="' + escapeHtml(githubHref) + '" target="_blank" rel="noopener">' +
          (english ? 'GitHub Releases ↗' : '前往 GitHub Releases ↗') +
        '</a>';
    }

    var winGrid = document.getElementById('windows-downloads-grid');
    var arm64Card = document.getElementById('windows-arm64-card');
    var arm64Pkg = packages && packages.arm64;
    if (arm64Pkg && arm64Pkg.name && winGrid) {
      var arm64Href = (websiteBaseUrl || '') + encodeURIComponent(arm64Pkg.name);
      var arm64SizeText = formatBytes(arm64Pkg.size);
      if (!arm64Card) {
        arm64Card = document.createElement('article');
        arm64Card.id = 'windows-arm64-card';
        arm64Card.className = 'download-card';
        var vbcableCard = document.getElementById('windows-vbcable-card');
        if (vbcableCard) {
          winGrid.insertBefore(arm64Card, vbcableCard);
        } else {
          winGrid.appendChild(arm64Card);
        }
      }
      arm64Card.innerHTML =
        '<div class="download-card-body">' +
          '<h2>' + (english ? 'Windows ARM64 Portable' : 'Windows ARM64 绿色版') +
            '<span class="download-badge is-windows">' + (english ? 'Snapdragon / ARM' : '骁龙 / ARM 设备') + '</span>' +
          '</h2>' +
          '<p>' + (english
            ? 'Native ARM64 build for Windows 11 on ARM PCs (such as Surface Pro and Snapdragon laptops). Unzip and run with built-in updates.'
            : '面向 Windows 11 ARM 电脑（如 Surface Pro、骁龙本）的原生 ARM64 版本，解压即用，支持应用内一键更新。') +
          '</p>' +
          '<div class="download-meta">' +
            '<span><code>' + escapeHtml(arm64Pkg.name) + '</code></span>' +
            (arm64SizeText ? '<span>' + escapeHtml(arm64SizeText) + '</span>' : '') +
            '<span>arm64 · .zip · Windows 11 ARM</span>' +
          '</div>' +
        '</div>' +
        '<div class="download-actions">' +
          '<a class="button primary" href="' + escapeHtml(arm64Href) + '" download>' +
            (english ? 'Download from Website ↓' : '从官网下载 ↓') +
          '</a>' +
          '<a class="button secondary" href="' + escapeHtml(githubHref) + '" target="_blank" rel="noopener">' +
            (english ? 'GitHub Releases ↗' : '前往 GitHub Releases ↗') +
          '</a>' +
        '</div>';
    } else if (arm64Card && arm64Card.parentNode) {
      arm64Card.parentNode.removeChild(arm64Card);
    }
  }

  detectPlatformHint();

  if (cardsContainer) {
    loadManifest('latest.json')
      .then(function (manifest) {
        renderMacPackages(manifest, '');
      })
      .catch(function () {
        return loadManifest('https://remote.zfdang.com/downloads/latest.json')
          .then(function (manifest) {
            renderMacPackages(manifest, 'https://remote.zfdang.com/downloads/');
          });
      })
      .catch(function () {
        if (statusNote) statusNote.hidden = true;
      });
  }

  if (winMeta && winActions) {
    loadManifest('windows-latest.json')
      .then(function (manifest) {
        renderWindowsPackage(manifest, '');
      })
      .catch(function () {
        return loadManifest('https://remote.zfdang.com/downloads/windows-latest.json')
          .then(function (manifest) {
            renderWindowsPackage(manifest, 'https://remote.zfdang.com/downloads/');
          });
      })
      .catch(function () {
        // Keep static GitHub Releases fallback links visible.
      });
  }
})();
