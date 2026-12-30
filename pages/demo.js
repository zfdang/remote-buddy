// Local illustration only: no microphone, network requests or text collection.
document.documentElement.classList.add('js');
const button = document.querySelector('#talk');
const art = document.querySelector('.hero-art');
const status = document.querySelector('#demo-status');
const english = document.documentElement.lang === 'en';
function start() { art.classList.add('is-listening'); status.textContent = english ? 'Button held: sending audio' : '语音键按下，传递声音'; }
function stop() { art.classList.remove('is-listening'); status.textContent = english ? 'Button released: over to your tool' : '语音键松开，交给输入工具'; }
button.addEventListener('pointerdown', event => { button.setPointerCapture(event.pointerId); start(); });
button.addEventListener('pointerup', stop);
button.addEventListener('pointercancel', stop);
button.addEventListener('lostpointercapture', stop);
button.addEventListener('keydown', event => { if (event.key === ' ' || event.key === 'Enter') { event.preventDefault(); start(); } });
button.addEventListener('keyup', event => { if (event.key === ' ' || event.key === 'Enter') stop(); });
button.addEventListener('blur', stop);

// Cathedral 3D Stage Gallery Controller
(function initCathedralGallery() {
  const stage = document.querySelector('#gallery-stage');
  const galleryPanel = document.querySelector('#gallery-panel');
  const indicatorsContainer = document.querySelector('#gallery-indicators');
  const categoryBtns = document.querySelectorAll('.category-btn');
  const prevBtn = document.querySelector('.stage-prev');
  const nextBtn = document.querySelector('.stage-next');
  const lightbox = document.querySelector('#gallery-lightbox');
  const lightboxImg = document.querySelector('#lightbox-img');
  const lightboxTitle = document.querySelector('#lightbox-title');
  const lightboxClose = document.querySelector('.lightbox-close');

  if (!stage || !indicatorsContainer) return;

  const english = document.documentElement.lang === 'en';

  const galleryDataZh = {
    settings: [
      {
        title: '通用设置',
        badge: '偏好设置',
        windowTitle: '通用设置 · Remote Buddy',
        src: 'assets/screenshots/general-zh.jpg?v=261230screens',
        alt: 'Remote Buddy 通用设置界面：三项状态概览、向导入口与分组偏好',
        desc: '查看权限与麦克风、遥控器连接和输入法集成三项状态，点击卡片直达对应设置。下方可重新运行向导，或调整应用显示、启动行为和语言。'
      },
      {
        title: '权限与麦克风',
        badge: '权限与驱动',
        windowTitle: '权限与麦克风 · Remote Buddy',
        src: 'assets/screenshots/permissions-zh.jpg?v=261230screens',
        alt: 'Remote Buddy 权限与麦克风界面：主程序权限、Remote Buddy HID Helper 按键独占助手与虚拟麦克风驱动状态',
        desc: '分别检查主程序权限（蓝牙、辅助功能、输入监控、发送全局快捷键）、Remote Buddy HID Helper 按键独占助手及 Remote Buddy Mic 虚拟麦克风驱动状态。缺少权限或驱动时，按页面提示处理。'
      },
      {
        title: '遥控器连接',
        badge: '多设备管理',
        windowTitle: '遥控器连接 · Remote Buddy',
        src: 'assets/screenshots/connection-zh.jpg?v=261230screens',
        alt: 'Remote Buddy 遥控器连接界面：G9N9N 与 G10S Pro BT 的折叠卡片头部、连接状态、电量、麦克风增益与语音键触发方式',
        desc: '可分别查看 G9N9N 和 G10S Pro BT 的连接状态、电量与硬件信息，调整麦克风增益，或为 G9N9N 选择智能切换或按住说话；卡片支持按需折叠，右侧菜单可重命名或移除设备。'
      },
      {
        title: '输入法集成',
        badge: '语音工具',
        windowTitle: '输入法与语音工具集成 · Remote Buddy',
        src: 'assets/screenshots/integration-zh.jpg?v=261230screens',
        alt: 'Remote Buddy 输入法与语音工具集成界面：豆包语音与 Voice Buddy（语音搭子）多模式切换、快捷按键与操作菜单',
        desc: '支持添加并管理多个语音集成模式（如豆包语音与 Voice Buddy 语音搭子），查看模式切换按键，并通过右侧操作菜单编辑、重命名或删除模式。'
      },
      {
        title: '按键映射',
        badge: '核心按键映射',
        windowTitle: '按键映射 · Remote Buddy',
        src: 'assets/screenshots/mapping-zh.jpg?v=261230screens',
        alt: 'Remote Buddy 按键映射设置界面：G9N9N 在 Chrome 中的应用专属映射，显示单击、双击和长按动作',
        desc: '点击遥控器按键即可配置单击、双击或长按动作，并支持按“适用应用”单独覆盖按键（G9N9N 内置 Safari / Chrome 浏览器预设，其余按键沿用默认）。每台遥控器独立保存配置，也可锁定当前选中按键。'
      },
      {
        title: '常用语编辑',
        badge: '常用语库管理',
        windowTitle: '常用语调整 · Remote Buddy',
        src: 'assets/screenshots/phrases-zh.jpg?v=261218screens',
        alt: 'Remote Buddy 常用语调整界面：小米遥控器按键分配、常用语库与短语编辑管理',
        desc: '编辑常用语列表，为方向键、确定键及功能键分配短语。在常用语面板中用遥控器选择要输入的内容。'
      },
      {
        title: '应用集成',
        badge: '可选自动聚焦',
        windowTitle: '应用集成 · Remote Buddy',
        src: 'assets/screenshots/application-integration-zh.jpg?v=261230screens',
        alt: '应用集成界面：自动聚焦输入框与可选应用原生语音模式（展开显示 ChatGPT 的原生语音快捷键与点按/按住设置）',
        desc: '为各应用统一配置自动聚焦输入框与可选的应用原生语音模式（如图中 ChatGPT 展开项）。聚焦失败仍可继续语音，必要时用 Command+V 粘贴结果。'
      },
      {
        title: '关于搭子',
        badge: '版本与更新',
        windowTitle: '关于搭子 · Remote Buddy',
        src: 'assets/screenshots/about-zh.jpg?v=261230screens',
        alt: 'Remote Buddy 关于界面：遥控搭子品牌区、赞赏码、当前版本、软件更新检查与排错应用日志',
        desc: '集中展示遥控搭子品牌信息与赞赏码、查看当前版本并检查软件更新，或启用排错日志、在访达中打开本地日志及复制诊断信息。'
      }
    ],
    wizard: [
      {
        title: '权限与麦克风',
        badge: '向导 · 权限与驱动',
        windowTitle: '权限与麦克风 · 首次使用向导',
        src: 'assets/screenshots/wizard-permissions-zh.jpg?v=261230screens',
        alt: '首次使用向导：5 项系统权限（含按键独占助手）与虚拟麦克风驱动检查',
        desc: '在这一步完成 5 项权限检查（含按键独占助手 Remote Buddy HID Helper）并确认 Remote Buddy Mic 虚拟麦克风驱动就绪。左下角可切换中文或英文。'
      },
      {
        title: '设备类型',
        badge: '向导 · 设备准备',
        windowTitle: '设备类型 · 首次使用向导',
        src: 'assets/screenshots/wizard-source-zh.jpg?v=261230screens',
        alt: '首次使用向导：遥控器型号列表与选中的 Chromecast Voice Remote（G9N9N）实拍图',
        desc: '选择遥控器型号，查看右侧的设备外观。各型号的适配进度见下方“支持范围”。'
      },
      {
        title: '连接遥控器',
        badge: '向导 · 蓝牙配对',
        windowTitle: '连接遥控器 · 首次使用向导',
        src: 'assets/screenshots/wizard-remote-zh.jpg?v=261230screens',
        alt: '首次使用向导：连接遥控器步骤，图解配对按键与实时连接检测',
        desc: '按提示完成蓝牙配对，再按一个非语音键确认连接。G9N9N 可先试 OK 键，遇到短报文丢弃的批次时可展开蓝牙日志全键兼容选项。'
      },
      {
        title: '按键测试',
        badge: '向导 · 按键反馈',
        windowTitle: '按键测试 · 首次使用向导',
        src: 'assets/screenshots/wizard-controls-zh.jpg?v=261230screens',
        alt: '首次使用向导：普通按键测试清单与实时检测状态',
        desc: '按三个不同的普通按键，确认向导收到输入。G9N9N 同样逐个测试普通按键。'
      },
      {
        title: '语音快捷键',
        badge: '向导 · 热键与模式',
        windowTitle: '选择语音快捷键 · 首次使用向导',
        src: 'assets/screenshots/wizard-driver-zh.jpg?v=261230screens',
        alt: '首次使用向导：选择发送给输入工具的语音快捷键（左 Ctrl + 左 Shift + N）及点按模式说明',
        desc: '选择发送给输入工具的语音快捷键（如左 Ctrl + 左 Shift + N，也支持 Fn/地球键、预设与自定义快捷键），并按输入工具支持情况设置点按模式，通过后续语音测试后生效。'
      },
      {
        title: '输入工具',
        badge: '向导 · 工具设置',
        windowTitle: '输入工具 · 首次使用向导',
        src: 'assets/screenshots/wizard-tool-zh.jpg?v=261230screens',
        alt: '首次使用向导：已选中 Voice Buddy（语音搭子），右侧展示快捷键和录音模式设置',
        desc: '在 Voice Buddy 中将快捷键和录音模式设为与向导一致。麦克风先试自动检测，收不到遥控器声音时再选 Remote Buddy Mic。'
      },
      {
        title: '语音测试',
        badge: '向导 · 语音测试',
        windowTitle: '语音测试 · 首次使用向导',
        src: 'assets/screenshots/wizard-test-zh.jpg?v=261230screens',
        alt: '首次使用向导：语音测试输入框、识别结果、麦克风增益调节与右侧实时检查全部通过状态',
        desc: '按住语音键说一句话，松开后查看输入工具返回的识别文字与右侧实时检查结果；需要时可直接调整麦克风增益。'
      },
      {
        title: '完成',
        badge: '向导 · 配置完成',
        windowTitle: '完成 · 首次使用向导',
        src: 'assets/screenshots/wizard-complete-zh.jpg?v=261230screens',
        alt: '首次使用向导：配置完成摘要，显示遥控器 G9N9N 与语音集成模式状态',
        desc: '核对遥控器、语音集成模式、快捷键与测试状态后，点击「打开遥控搭子」即可完成向导并开始使用。'
      }
    ]
  };

  const galleryDataEn = {
    settings: [
      {
        title: 'General Settings',
        badge: 'Preferences',
        windowTitle: 'General Settings · Remote Buddy',
        src: 'assets/screenshots/general-en.jpg?v=261218screens',
        alt: 'Remote Buddy General Settings interface: three status cards, setup wizard entry, and grouped preferences',
        desc: 'Review permissions & microphone, connected remotes, and input integration in three status cards. Open settings from each card, restart setup, or adjust display, launch, and language preferences.'
      },
      {
        title: 'Permissions & Microphone',
        badge: 'Permissions & Driver',
        windowTitle: 'Permissions & Microphone · Remote Buddy',
        src: 'assets/screenshots/permissions-en.jpg?v=261218screens',
        alt: 'Remote Buddy Permissions interface: Bluetooth, Input Monitoring, Accessibility, Send Global Shortcuts, and virtual microphone status',
        desc: 'Check Bluetooth, Input Monitoring, Accessibility, and Send Global Shortcuts permissions, plus the Remote Buddy Mic driver. Follow the page’s instructions if anything is missing.'
      },
      {
        title: 'Devices',
        badge: 'Multi-device',
        windowTitle: 'Devices · Remote Buddy',
        src: 'assets/screenshots/connection-en.jpg?v=261218screens',
        alt: 'Remote Buddy Devices interface example: Xiaomi and G9N9N remotes, Bluetooth device names, battery level, microphone gain, G9N9N Smart Toggle / Hold to Talk switch, and usage tips',
        desc: 'Check Bluetooth device names, connection status, battery level, button integration path, and hardware details for each remote, and set per-device microphone gain (0–24 dB). Switch G9N9N voice button mode and review model-specific voice limits and LED indicators.'
      },
      {
        title: 'Voice Tools',
        badge: 'Integrations',
        windowTitle: 'Voice Tools Integration · Remote Buddy',
        src: 'assets/screenshots/integration-en.jpg?v=261218screens',
        alt: 'Remote Buddy Voice Tools interface with Voice Buddy selected',
        desc: 'Review the shortcut and trigger mode for Voice Buddy. Open the setup wizard to check the shortcut and microphone, then try a sentence.'
      },
      {
        title: 'Button Mapping',
        badge: 'Core Mapping',
        windowTitle: 'Button Mapping · Remote Buddy',
        src: 'assets/screenshots/mapping-en.jpg?v=261218screens',
        alt: 'Remote Buddy Button Mapping interface: All Applications defaults and per-app overrides for single, double, and long-press actions',
        desc: 'Click a remote button to configure its single, double, or long-press action, or add Application overrides while keeping defaults for other keys (G9N9N ships with Safari and Chrome browser presets). Each remote saves its own layout independently.'
      },
      {
        title: 'Common Phrases',
        badge: 'Phrase Editor',
        windowTitle: 'Common Phrases · Remote Buddy',
        src: 'assets/screenshots/phrases-en.jpg?v=261218screens',
        alt: 'Remote Buddy Common Phrases interface: Xiaomi remote button assignments and custom phrase library editor',
        desc: 'Edit phrase lists and assign phrases to the directional pad, OK, and extra remote buttons. Use the remote to choose text from the phrase panel.'
      },
      {
        title: 'App Integrations',
        badge: 'Optional Focus',
        windowTitle: 'App Integrations · Remote Buddy',
        src: 'assets/screenshots/application-integration-en.jpg?v=261218screens',
        alt: 'App integrations: switches for WeChat, Antigravity, ChatGPT, Claude, DeepSeek Harness, Hermes, and WorkBuddy, selected-input behavior, and voice-key guidance',
        desc: 'Keep your selected text box, or locate the conversation input when needed. Enable apps individually or together. Voice continues if focus fails; use Command+V to paste the result if needed.'
      },
      {
        title: 'About Remote Buddy',
        badge: 'Version & Updates',
        windowTitle: 'About Remote Buddy · Remote Buddy',
        src: 'assets/screenshots/about-en.jpg?v=261218screens',
        alt: 'Remote Buddy About interface: version, preview updates switch, update check, diagnostics and logs',
        desc: 'Check the current version, toggle preview updates, check for software updates, copy diagnostics or open local logs, and access both direct website downloads and GitHub Releases.'
      }
    ],
    wizard: [
      {
        title: 'Permissions & Mic',
        badge: 'Wizard · System & Driver',
        windowTitle: 'Permissions & Microphone · Setup Wizard',
        src: 'assets/screenshots/wizard-permissions-en.jpg?v=261218screens',
        alt: 'Setup Wizard: system permissions and virtual microphone driver check',
        desc: 'Review system permissions and the Remote Buddy Mic driver here. Switch between English and Chinese at the bottom left. You can also skip initial setup and run the wizard later from General Settings.'
      },
      {
        title: 'Device Type',
        badge: 'Wizard · Device Choice',
        windowTitle: 'Control Source · Setup Wizard',
        src: 'assets/screenshots/wizard-source-en.jpg?v=261218screens',
        alt: 'Setup Wizard: remote model list with the selected Chromecast Voice Remote (G9N9N) photograph',
        desc: 'Choose a remote model and view its appearance on the right. See Compatibility below for each model’s support status.'
      },
      {
        title: 'Connect Remote',
        badge: 'Wizard · Pairing',
        windowTitle: 'Connect Remote · Setup Wizard',
        src: 'assets/screenshots/wizard-remote-en.jpg?v=261218screens',
        alt: 'Setup Wizard: Remote pairing illustration and live connection status check',
        desc: 'Follow the Bluetooth pairing instructions, then press a button other than Voice to confirm the connection. Try OK first on a G9N9N, and expand Bluetooth Log Compatibility if short reports are dropped.'
      },
      {
        title: 'Button Test',
        badge: 'Wizard · Button Check',
        windowTitle: 'Button Test · Setup Wizard',
        src: 'assets/screenshots/wizard-controls-en.jpg?v=261218screens',
        alt: 'Setup Wizard: ordinary button checklist with live detection status',
        desc: 'Press three different ordinary buttons to check that input arrives. For G9N9N, test individual ordinary buttons in the same way.'
      },
      {
        title: 'Voice Trigger',
        badge: 'Wizard · Hotkey & Mode',
        windowTitle: 'Voice Trigger · Setup Wizard',
        src: 'assets/screenshots/wizard-driver-en.jpg?v=261218screens',
        alt: 'Setup Wizard: choose voice shortcut (Control+Shift+R, Fn/Globe, or custom shortcut) and tap/hold mode',
        desc: 'Pick the voice shortcut sent to your input tool (Control+Shift+R recommended by default, alongside Fn/Globe, presets, or custom hotkeys) and choose Hold or Tap Mode. New settings take effect once the voice test passes.'
      },
      {
        title: 'Input Tool',
        badge: 'Wizard · Tool Setup',
        windowTitle: 'Input Tool · Setup Wizard',
        src: 'assets/screenshots/wizard-tool-en.jpg?v=261218screens',
        alt: 'Setup Wizard: Voice Buddy selected with its shortcut and recording mode settings on the right',
        desc: 'Match the shortcut and recording mode in Voice Buddy to the ones in the wizard. Try automatic microphone selection first. If Voice Buddy misses audio from the remote, select Remote Buddy Mic.'
      },
      {
        title: 'Voice Test',
        badge: 'Wizard · Speech Test',
        windowTitle: 'Voice Test · Setup Wizard',
        src: 'assets/screenshots/wizard-test-en.jpg?v=261218screens',
        alt: 'Setup Wizard: voice test text field, microphone gain, and test status',
        desc: 'Hold the voice button, speak, then release and check the text returned by your input tool. Adjust microphone gain if needed. The screenshot shows the waiting state.'
      }
    ]
  };

  const galleryData = english ? galleryDataEn : galleryDataZh;
  let currentTrack = 'settings';
  let currentIndex = 0;

  function renderTrack(trackKey, startIndex) {
    currentTrack = trackKey;
    const items = galleryData[trackKey] || [];
    currentIndex = Math.max(0, Math.min(startIndex || 0, items.length - 1));

    stage.innerHTML = '';
    indicatorsContainer.innerHTML = '';

    items.forEach((item, index) => {
      const slide = document.createElement('div');
      slide.className = 'stage-slide';
      slide.setAttribute('role', 'group');
      slide.setAttribute('aria-label', `${item.title} (${index + 1}/${items.length})`);
      slide.dataset.index = index;

      slide.innerHTML = `
        <img src="${item.src}" alt="${item.alt}" width="1380" height="1044" loading="${index === 0 ? 'eager' : 'lazy'}">
      `;

      slide.addEventListener('click', () => {
        if (index === currentIndex) {
          openLightbox(item);
        } else {
          goToIndex(index);
        }
      });

      stage.appendChild(slide);

      const ind = document.createElement('button');
      ind.className = 'gallery-indicator-btn' + (index === currentIndex ? ' is-active' : '');
      ind.type = 'button';
      ind.setAttribute('aria-pressed', index === currentIndex ? 'true' : 'false');
      ind.innerHTML = `<span class="indicator-step">${index + 1}</span><span>${item.title}</span>`;
      ind.addEventListener('click', () => goToIndex(index));
      indicatorsContainer.appendChild(ind);
    });

    updateStage();
  }

  function updateStage() {
    const slides = stage.querySelectorAll('.stage-slide');
    const indicators = indicatorsContainer.querySelectorAll('.gallery-indicator-btn');

    slides.forEach((slide, index) => {
      slide.classList.remove('slide-active', 'slide-prev', 'slide-next', 'slide-hidden-left', 'slide-hidden-right');
      const diff = index - currentIndex;
      if (diff === 0) {
        slide.classList.add('slide-active');
        slide.setAttribute('tabindex', '0');
      } else if (diff === -1) {
        slide.classList.add('slide-prev');
        slide.setAttribute('tabindex', '-1');
      } else if (diff === 1) {
        slide.classList.add('slide-next');
        slide.setAttribute('tabindex', '-1');
      } else if (diff < -1) {
        slide.classList.add('slide-hidden-left');
        slide.setAttribute('tabindex', '-1');
      } else {
        slide.classList.add('slide-hidden-right');
        slide.setAttribute('tabindex', '-1');
      }
    });

    indicators.forEach((ind, index) => {
      ind.classList.toggle('is-active', index === currentIndex);
      ind.setAttribute('aria-pressed', index === currentIndex ? 'true' : 'false');
    });
  }

  function goToIndex(newIndex) {
    const items = galleryData[currentTrack] || [];
    if (!items.length) return;
    currentIndex = (newIndex + items.length) % items.length;
    updateStage();
  }

  function openLightbox(item) {
    if (!lightbox || !lightboxImg) return;
    lightboxImg.src = item.src;
    lightboxImg.alt = item.alt;
    if (lightboxTitle) lightboxTitle.textContent = item.windowTitle;
    if (typeof lightbox.showModal === 'function') {
      lightbox.showModal();
    }
  }

  function closeLightbox() {
    if (!lightbox) return;
    if (typeof lightbox.close === 'function') {
      lightbox.close();
    }
  }

  if (prevBtn) prevBtn.addEventListener('click', () => goToIndex(currentIndex - 1));
  if (nextBtn) nextBtn.addEventListener('click', () => goToIndex(currentIndex + 1));

  categoryBtns.forEach(btn => {
    const label = btn.textContent.replace(/\s*\(\d+\)\s*$/, '');
    btn.textContent = `${label} (${(galleryData[btn.dataset.track] || []).length})`;
    btn.setAttribute('aria-selected', btn.classList.contains('is-active') ? 'true' : 'false');
    btn.addEventListener('click', () => {
      categoryBtns.forEach(b => {
        b.classList.remove('is-active');
        b.setAttribute('aria-selected', 'false');
      });
      btn.classList.add('is-active');
      btn.setAttribute('aria-selected', 'true');
      if (galleryPanel && btn.id) {
        galleryPanel.setAttribute('aria-labelledby', btn.id);
      }
      renderTrack(btn.dataset.track, 0);
    });
  });

  if (lightboxClose) lightboxClose.addEventListener('click', closeLightbox);
  if (lightbox) {
    lightbox.addEventListener('click', event => {
      if (event.target === lightbox) closeLightbox();
    });
  }

  stage.addEventListener('keydown', event => {
    if (event.key === 'ArrowLeft') {
      event.preventDefault();
      goToIndex(currentIndex - 1);
    } else if (event.key === 'ArrowRight') {
      event.preventDefault();
      goToIndex(currentIndex + 1);
    } else if (event.key === 'Enter' || event.key === ' ') {
      event.preventDefault();
      const currentItem = (galleryData[currentTrack] || [])[currentIndex];
      if (currentItem) openLightbox(currentItem);
    }
  });

  let touchStartX = 0;
  stage.addEventListener('touchstart', event => {
    touchStartX = event.changedTouches[0].screenX;
  }, { passive: true });
  stage.addEventListener('touchend', event => {
    const diff = event.changedTouches[0].screenX - touchStartX;
    if (Math.abs(diff) > 40) {
      if (diff > 0) goToIndex(currentIndex - 1);
      else goToIndex(currentIndex + 1);
    }
  }, { passive: true });

  renderTrack('settings', 0);
})();


