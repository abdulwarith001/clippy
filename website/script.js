(() => {
  "use strict";

  const META_SCHEME = document.querySelector('meta[name="color-scheme"]');
  const LOADER = document.getElementById("loader");
  const LOADER_FILL = document.getElementById("loader-fill");
  const LOADER_LABEL = document.getElementById("loader-label");
  const LOADER_ICON = document.getElementById("loader-icon");

  const PAGE_SHELL = document.getElementById("page-shell");
  const THEME_TOGGLE = document.getElementById("theme-toggle");
  const TEAR_LAYER = document.getElementById("tear-layer");

  const PHONE_SCREEN = document.getElementById("iphone-screen");
  const STATUS_BAR = document.getElementById("status-bar");
  const ISLAND = document.getElementById("dynamic-island");
  const HOME_INDICATOR = document.getElementById("home-indicator");
  const APP_VIEWPORT = document.getElementById("app-viewport");

  const APP_NOTES = document.getElementById("app-notes");
  const APP_MESSAGES = document.getElementById("app-messages");
  const APP_SAFARI = document.getElementById("app-safari");
  const APP_CLIPPY = document.getElementById("app-clippy");

  const TARGET_NOTES = document.getElementById("target-notes");
  const TARGET_MESSAGES = document.getElementById("target-messages");
  const TARGET_SAFARI = document.getElementById("target-safari");
  const HOME_CLIPPY_APP = document.getElementById("home-clippy-app");

  const ALERT_BACKDROP = document.getElementById("ios-alert-backdrop");
  const ALERT_TITLE = document.getElementById("ios-alert-title");
  const ALERT_MSG = document.getElementById("ios-alert-msg");
  const ALERT_COPY = document.getElementById("ios-alert-copy");

  const CLIPPY_FILTER = document.getElementById("clippy-filter");
  const CLIPPY_ROWS = Array.from(document.querySelectorAll(".clippy-row"));

  const HAND_LAYER = document.getElementById("hand-layer");
  const HAND = document.getElementById("hand-actor");
  const RIPPLE = document.getElementById("touch-ripple");

  const PLAY_PAUSE_BTN = document.getElementById("play-pause-btn");
  const PLAY_PAUSE_LABEL = document.getElementById("play-pause-label");
  const REPLAY_BTN = document.getElementById("replay-btn");
  const RAIL_ITEMS = Array.from(document.querySelectorAll(".rail-item"));
  const CAPTION = document.getElementById("scene-caption");

  const STORY_COPY = document.getElementById("story-copy");
  const STORY_EYEBROW = document.getElementById("story-eyebrow");
  const STORY_TITLE = document.getElementById("story-title");
  const STORY_DESC = document.getElementById("story-desc");

  const SCENES = [
    {
      eyebrow: "01 / 04 · NOTES",
      title: "Copy like you always do.",
      desc: "Long-press any text on your iPhone and confirm Copy. Your snippet is captured cleanly without breaking your flow.",
    },
    {
      eyebrow: "02 / 04 · MESSAGES",
      title: "Keep moving between apps.",
      desc: "Grab a message, address, or quick note — copying something new never overwrites what came before.",
    },
    {
      eyebrow: "03 / 04 · SAFARI",
      title: "Links stay intact, too.",
      desc: "Copy URLs straight from Safari without juggling extra tabs, drafts, or chat-to-self threads.",
    },
    {
      eyebrow: "04 / 04 · CLIPPY",
      title: "Every copy, waiting in Clippy.",
      desc: "Swipe up, open Clippy, and find all 3 clips organized in one searchable, local-only list.",
    },
  ];

  const reducedMotion = window.matchMedia("(prefers-reduced-motion: reduce)");
  const osDark = window.matchMedia("(prefers-color-scheme: dark)");

  let isTearing = false;
  let isPaused = false;
  let runToken = 0;
  let waitResolve = null;

  /* =========================================================
     Theme helpers (follows modern color-scheme meta guidance)
     ========================================================= */
  function getEffectiveScheme() {
    const content = META_SCHEME.content;
    if (content === "light" || content === "dark") return content;
    return osDark.matches ? "dark" : "light";
  }

  function applySchemeValue(targetScheme) {
    const systemScheme = osDark.matches ? "dark" : "light";
    try {
      if (targetScheme === systemScheme) {
        localStorage.removeItem("color-scheme");
        META_SCHEME.content = "light dark";
      } else {
        localStorage.setItem("color-scheme", targetScheme);
        META_SCHEME.content = targetScheme;
      }
    } catch {
      META_SCHEME.content = targetScheme;
    }
  }

  window.addEventListener("storage", (event) => {
    if (event.key !== "color-scheme") return;
    META_SCHEME.content =
      event.newValue === "light" || event.newValue === "dark"
        ? event.newValue
        : "light dark";
  });

  /* =========================================================
     Dramatic Scissor Paper-Tear Theme Transition (~3.0s)
     Peek → 7 rhythmic snips with progressive V-tear & flecks →
     Brief hang → 3D curled fling revealing the new theme
     ========================================================= */
  function buildTornSeamPoints(segments = 28) {
    const points = [];
    for (let i = 0; i <= segments; i++) {
      const y = 100 - (i / segments) * 100; // bottom (100%) → top (0%)
      const isEdge = i === 0 || i === segments;
      const jitter = isEdge ? 0 : (Math.random() - 0.5) * 4.6;
      points.push({ x: 50 + jitter, y });
    }
    return points;
  }

  function computeProgressivePoints(basePoints, scissorY, side, spreadFactor) {
    const dir = side === "left" ? -1 : 1;
    return basePoints.map((p) => {
      if (p.y <= scissorY) {
        // Overlap uncut halves slightly so subpixel AA never leaks the theme underneath
        return { x: p.x - dir * 0.35, y: p.y };
      }
      const distBelow = p.y - scissorY;
      // Progressive V-peel that opens smoothly behind the scissor blades
      const openOffset = Math.min(20, Math.pow(distBelow / 100, 1.18) * spreadFactor);
      return { x: p.x + dir * openOffset, y: p.y };
    });
  }

  function pointsToPolygon(points, side) {
    const seam = points.map((p) => `${p.x.toFixed(2)}% ${p.y.toFixed(2)}%`).join(", ");
    if (side === "left") {
      return `polygon(-25% 100%, ${seam}, -25% 0%)`;
    }
    return `polygon(125% 100%, ${seam}, 125% 0%)`;
  }

  function pointsToSvgPath(points) {
    return points
      .map((p, idx) => `${idx === 0 ? "M" : "L"} ${p.x.toFixed(2)} ${p.y.toFixed(2)}`)
      .join(" ");
  }

  function sanitizeClone(root) {
    root.removeAttribute("id");
    root.setAttribute("aria-hidden", "true");
    root.setAttribute("inert", "");
    root.querySelectorAll("[id]").forEach((el) => el.removeAttribute("id"));
    return root;
  }

  function createScissorsElement() {
    const wrap = document.createElement("div");
    wrap.className = "cut-scissors";
    wrap.innerHTML = `
      <svg viewBox="0 0 128 128" width="128" height="128" fill="none">
        <defs>
          <linearGradient id="blade-steel-l" x1="28" y1="8" x2="66" y2="58" gradientUnits="userSpaceOnUse">
            <stop offset="0%" stop-color="#f8fafc"/>
            <stop offset="48%" stop-color="#cbd5e1"/>
            <stop offset="100%" stop-color="#64748b"/>
          </linearGradient>
          <linearGradient id="blade-steel-r" x1="100" y1="8" x2="62" y2="58" gradientUnits="userSpaceOnUse">
            <stop offset="0%" stop-color="#ffffff"/>
            <stop offset="48%" stop-color="#d4d4d8"/>
            <stop offset="100%" stop-color="#52525b"/>
          </linearGradient>
          <linearGradient id="brass-rivet" x1="58" y1="52" x2="70" y2="64" gradientUnits="userSpaceOnUse">
            <stop offset="0%" stop-color="#fef08a"/>
            <stop offset="55%" stop-color="#ca8a04"/>
            <stop offset="100%" stop-color="#713f12"/>
          </linearGradient>
        </defs>

        <!-- Left blade + ergonomic dark ring -->
        <g class="scissor-blade-left" id="blade-left">
          <path d="M64 58 L36 6 C33 1 40 0 45 5 L69 54 Z" fill="url(#blade-steel-l)" stroke="#334155" stroke-width="1.5" stroke-linejoin="round"/>
          <path d="M41 7 L64 52" stroke="rgba(255,255,255,0.85)" stroke-width="1.1" stroke-linecap="round"/>
          <path d="M64 58 L46 86" stroke="#27272a" stroke-width="7.5" stroke-linecap="round"/>
          <path d="M63 59 L46 86" stroke="#52525b" stroke-width="2" stroke-linecap="round" opacity="0.6"/>
          <ellipse cx="38" cy="100" rx="13.5" ry="15.5" transform="rotate(-14 38 100)" fill="none" stroke="#18181b" stroke-width="7.2"/>
          <ellipse cx="38" cy="100" rx="13.5" ry="15.5" transform="rotate(-14 38 100)" fill="none" stroke="#71717a" stroke-width="1.5"/>
        </g>

        <!-- Right blade + ergonomic dark ring -->
        <g class="scissor-blade-right" id="blade-right">
          <path d="M64 58 L92 6 C95 1 88 0 83 5 L59 54 Z" fill="url(#blade-steel-r)" stroke="#334155" stroke-width="1.5" stroke-linejoin="round"/>
          <path d="M87 7 L64 52" stroke="rgba(255,255,255,0.9)" stroke-width="1.1" stroke-linecap="round"/>
          <path d="M64 58 L82 86" stroke="#27272a" stroke-width="7.5" stroke-linecap="round"/>
          <path d="M65 59 L82 86" stroke="#52525b" stroke-width="2" stroke-linecap="round" opacity="0.6"/>
          <ellipse cx="90" cy="100" rx="13.5" ry="15.5" transform="rotate(14 90 100)" fill="none" stroke="#18181b" stroke-width="7.2"/>
          <ellipse cx="90" cy="100" rx="13.5" ry="15.5" transform="rotate(14 90 100)" fill="none" stroke="#71717a" stroke-width="1.5"/>
        </g>

        <!-- Machined brass pivot rivet -->
        <circle cx="64" cy="58" r="5.6" fill="url(#brass-rivet)" stroke="#27272a" stroke-width="1.4"/>
        <circle cx="64" cy="58" r="1.8" fill="#422006"/>
      </svg>
    `;
    return wrap;
  }

  function createPaperEdgeOverlay(strokeOuter, strokeInner) {
    const svg = document.createElementNS("http://www.w3.org/2000/svg", "svg");
    svg.setAttribute("class", "paper-edge-svg");
    svg.setAttribute("viewBox", "0 0 100 100");
    svg.setAttribute("preserveAspectRatio", "none");

    const outer = document.createElementNS("http://www.w3.org/2000/svg", "path");
    outer.setAttribute("fill", "none");
    outer.setAttribute("stroke", strokeOuter);
    outer.setAttribute("stroke-width", "6");
    outer.setAttribute("vector-effect", "non-scaling-stroke");
    outer.setAttribute("stroke-linejoin", "round");

    const inner = document.createElementNS("http://www.w3.org/2000/svg", "path");
    inner.setAttribute("fill", "none");
    inner.setAttribute("stroke", strokeInner);
    inner.setAttribute("stroke-width", "2.2");
    inner.setAttribute("vector-effect", "non-scaling-stroke");
    inner.setAttribute("stroke-linejoin", "round");

    svg.appendChild(outer);
    svg.appendChild(inner);
    return { svg, outer, inner };
  }

  function spawnPaperFlecks(xPx, yPx, color, count = 3) {
    for (let i = 0; i < count; i++) {
      const fleck = document.createElement("span");
      fleck.className = "paper-fleck";
      fleck.style.background = color;
      fleck.style.left = `${xPx.toFixed(1)}px`;
      fleck.style.top = `${yPx.toFixed(1)}px`;
      fleck.style.width = `${(4 + Math.random() * 6).toFixed(1)}px`;
      fleck.style.height = `${(3 + Math.random() * 4).toFixed(1)}px`;
      TEAR_LAYER.appendChild(fleck);

      const driftX = (Math.random() - 0.5) * 140;
      const driftY = 70 + Math.random() * 140;
      const rot = (Math.random() - 0.5) * 520;
      const anim = fleck.animate(
        [
          { transform: "translate3d(0, 0, 0) rotate(0deg)", opacity: 1 },
          { transform: `translate3d(${driftX.toFixed(1)}px, ${driftY.toFixed(1)}px, 0) rotate(${rot.toFixed(0)}deg)`, opacity: 0 },
        ],
        { duration: 680 + Math.random() * 340, easing: "cubic-bezier(0.22, 0.72, 0.32, 1)", fill: "forwards" }
      );
      anim.finished.then(() => fleck.remove()).catch(() => fleck.remove());
    }
  }

  function waitMs(ms) {
    return new Promise((resolve) => setTimeout(resolve, ms));
  }

  async function toggleThemeWithScissors() {
    if (isTearing) return;

    const oldScheme = getEffectiveScheme();
    const newScheme = oldScheme === "dark" ? "light" : "dark";

    if (reducedMotion.matches) {
      applySchemeValue(newScheme);
      return;
    }

    isTearing = true;
    THEME_TOGGLE.disabled = true;

    const seam = buildTornSeamPoints(28);
    // Thick raw paper pulp + seam shadow along the torn lip
    const outerLip = oldScheme === "light" ? "rgba(255, 255, 255, 0.96)" : "rgba(74, 74, 82, 0.9)";
    const innerLip = oldScheme === "light" ? "rgba(205, 198, 186, 0.9)" : "rgba(22, 22, 26, 0.9)";
    const fleckColor = oldScheme === "light" ? "#faf9f5" : "#383840";

    const scrollY = window.scrollY;
    const buildHalf = (side) => {
      const half = document.createElement("div");
      half.className = "paper-half";
      half.style.colorScheme = oldScheme;
      half.style.clipPath = pointsToPolygon(seam, side);
      half.style.transformOrigin = side === "left" ? "10% 100%" : "90% 100%";

      const clone = sanitizeClone(PAGE_SHELL.cloneNode(true));
      if (scrollY > 0) {
        clone.style.transform = `translate3d(0, ${-scrollY}px, 0)`;
        const clonedHeader = clone.querySelector(".top-bar");
        if (clonedHeader) {
          clonedHeader.style.position = "relative";
          clonedHeader.style.transform = `translate3d(0, ${scrollY}px, 0)`;
        }
      }
      const edge = createPaperEdgeOverlay(outerLip, innerLip);
      // Start with empty seam stroke so the uncut page shows zero preview line
      edge.outer.setAttribute("d", "");
      edge.inner.setAttribute("d", "");

      half.appendChild(clone);
      half.appendChild(edge.svg);
      return { half, edge };
    };

    const left = buildHalf("left");
    const right = buildHalf("right");
    const scissors = createScissorsElement();
    const bladeLeft = scissors.querySelector("#blade-left");
    const bladeRight = scissors.querySelector("#blade-right");

    const vh = window.innerHeight;
    const vw = window.innerWidth;

    const setScissorsPose = (yPx, angleDeg, openDeg) => {
      scissors.style.transform = `translate3d(0, ${yPx.toFixed(1)}px, 0) rotate(${angleDeg.toFixed(1)}deg)`;
      bladeLeft.style.transform = `rotate(${(-openDeg).toFixed(1)}deg)`;
      bladeRight.style.transform = `rotate(${openDeg.toFixed(1)}deg)`;
    };

    setScissorsPose(vh + 70, 0, 26);
    TEAR_LAYER.replaceChildren(left.half, right.half, scissors);
    TEAR_LAYER.classList.add("is-running");

    // Force paint of the frozen old-theme layer before flipping underlying root scheme
    left.half.getBoundingClientRect();
    applySchemeValue(newScheme);

    // Phase 1: Dramatic peek from bottom center (~280ms)
    const peekAnim = scissors.animate(
      [
        { transform: `translate3d(0, ${(vh + 70).toFixed(1)}px, 0) rotate(0deg)` },
        { transform: `translate3d(0, ${(vh - 18).toFixed(1)}px, 0) rotate(-3deg)` },
      ],
      { duration: 280, easing: "cubic-bezier(0.22, 1, 0.36, 1)", fill: "forwards" }
    );
    await peekAnim.finished.catch(() => {});
    peekAnim.cancel();
    setScissorsPose(vh - 18, -3, 28);
    await waitMs(110);

    // Phase 2: Rhythmic 7-snip cut upward with progressive V-tear & falling paper flecks
    const snips = 7;
    const cutStartMs = performance.now();
    const cutTotalMs = 1520;
    let lastSnipIdx = -1;

    await new Promise((resolve) => {
      const tick = (now) => {
        const rawT = Math.min(1, (now - cutStartMs) / cutTotalMs);
        // Combine smooth climb with stepped snip rhythm (bite → advance → bite)
        const snipPhase = rawT * snips;
        const snipIdx = Math.floor(snipPhase);
        const within = snipPhase - snipIdx;

        // Blade opens wide before bite, snaps shut at 0.55 of each cycle
        const openDeg = within < 0.45
          ? 2 + (within / 0.45) * 26
          : 28 - ((within - 0.45) / 0.55) * 26;

        // Slight step deceleration right as blades snap shut
        const easedStep = (snipIdx + Math.pow(within, 1.3)) / snips;
        const cutProgress = Math.min(1, easedStep);
        const scissorYPercent = 100 - cutProgress * 104;
        const scissorYPx = (scissorYPercent / 100) * vh;
        const tilt = Math.sin(snipPhase * Math.PI) * 5.5;

        setScissorsPose(scissorYPx, tilt, openDeg);

        // Emit crisp fluttering paper shreds on every snip!
        if (snipIdx > lastSnipIdx && rawT > 0.04 && rawT < 0.98) {
          lastSnipIdx = snipIdx;
          spawnPaperFlecks(vw * 0.5, Math.max(20, scissorYPx - 24), fleckColor, 4);
        }

        // Progressive V-crack widens strictly behind the scissor blades
        const spread = 8 + cutProgress * 14;
        const leftPts = computeProgressivePoints(seam, Math.max(0, scissorYPercent), "left", spread);
        const rightPts = computeProgressivePoints(seam, Math.max(0, scissorYPercent), "right", spread);

        left.half.style.clipPath = pointsToPolygon(leftPts, "left");
        right.half.style.clipPath = pointsToPolygon(rightPts, "right");

        const leftCut = leftPts.filter((p) => p.y >= Math.max(0, scissorYPercent));
        const rightCut = rightPts.filter((p) => p.y >= Math.max(0, scissorYPercent));
        const leftD = leftCut.length > 1 ? pointsToSvgPath(leftCut) : "";
        const rightD = rightCut.length > 1 ? pointsToSvgPath(rightCut) : "";
        left.edge.outer.setAttribute("d", leftD);
        left.edge.inner.setAttribute("d", leftD);
        right.edge.outer.setAttribute("d", rightD);
        right.edge.inner.setAttribute("d", rightD);

        if (rawT < 1) {
          requestAnimationFrame(tick);
        } else {
          resolve();
        }
      };
      requestAnimationFrame(tick);
    });

    // Clear scissors cleanly above top edge
    const exitScissors = scissors.animate(
      [
        { transform: scissors.style.transform, opacity: 1 },
        { transform: "translate3d(0, -190px, 0) rotate(8deg)", opacity: 0 },
      ],
      { duration: 260, easing: "cubic-bezier(0.4, 0, 1, 1)", fill: "forwards" }
    );

    // Phase 3: Dramatic split-second hang with the torn page parted down the middle
    await waitMs(150);

    // Phase 4: Heavy 3D curled paper rip & fling off both sides (~1.05s)
    const leftFling = left.half.animate(
      [
        { transform: "translate3d(0, 0, 0) rotateY(0deg) rotateZ(0deg)", opacity: 1, offset: 0 },
        { transform: "translate3d(-7vw, 1.5vh, 0) rotateY(8deg) rotateZ(-4.5deg)", opacity: 1, offset: 0.25 },
        { transform: "translate3d(-118vw, 18vh, -80px) rotateY(28deg) rotateZ(-25deg)", opacity: 0.78, offset: 1 },
      ],
      { duration: 1080, easing: "cubic-bezier(0.32, 0.04, 0.42, 1)", fill: "forwards" }
    );

    const rightFling = right.half.animate(
      [
        { transform: "translate3d(0, 0, 0) rotateY(0deg) rotateZ(0deg)", opacity: 1, offset: 0 },
        { transform: "translate3d(7vw, 1.5vh, 0) rotateY(-8deg) rotateZ(4.5deg)", opacity: 1, offset: 0.25 },
        { transform: "translate3d(118vw, 20vh, -80px) rotateY(-28deg) rotateZ(25deg)", opacity: 0.78, offset: 1 },
      ],
      { duration: 1080, easing: "cubic-bezier(0.32, 0.04, 0.42, 1)", fill: "forwards" }
    );

    await Promise.allSettled([exitScissors.finished, leftFling.finished, rightFling.finished]);

    TEAR_LAYER.classList.remove("is-running");
    TEAR_LAYER.replaceChildren();
    THEME_TOGGLE.disabled = false;
    isTearing = false;
  }

  THEME_TOGGLE.addEventListener("click", toggleThemeWithScissors);

  /* =========================================================
     Real Browser Loading Gate
     ========================================================= */
  async function waitForPageReady() {
    let progress = 12;
    const bump = (value, label) => {
      progress = Math.max(progress, value);
      LOADER_FILL.style.width = `${progress}%`;
      if (label) LOADER_LABEL.textContent = label;
    };

    const windowLoaded =
      document.readyState === "complete"
        ? Promise.resolve()
        : new Promise((resolve) => window.addEventListener("load", resolve, { once: true }));

    const fontsReady = document.fonts ? document.fonts.ready : Promise.resolve();
    const iconReady =
      LOADER_ICON && typeof LOADER_ICON.decode === "function"
        ? LOADER_ICON.decode().catch(() => {})
        : Promise.resolve();

    await fontsReady.then(() => bump(48, "Fonts ready…"));
    await iconReady.then(() => bump(76, "Assets loaded…"));
    await windowLoaded.then(() => bump(100, "Action!"));

    // Brief beat so the filled bar reads smoothly without stalling
    await new Promise((r) => setTimeout(r, reducedMotion.matches ? 40 : 280));
    LOADER.classList.add("is-done");
  }

  /* =========================================================
     Deterministic Movie Timeline Helpers
     ========================================================= */
  function sleep(ms, token) {
    return new Promise((resolve) => {
      let remaining = ms;
      let started = performance.now();
      let timerId = null;

      const tick = () => {
        if (token !== runToken) {
          resolve(false);
          return;
        }
        if (isPaused) {
          waitResolve = () => {
            if (token !== runToken) {
              resolve(false);
              return;
            }
            started = performance.now();
            timerId = setTimeout(tick, remaining);
          };
          return;
        }
        const elapsed = performance.now() - started;
        if (elapsed >= remaining - 4) {
          resolve(true);
        } else {
          remaining -= elapsed;
          started = performance.now();
          timerId = setTimeout(tick, remaining);
        }
      };

      timerId = setTimeout(tick, remaining);
      void timerId;
    });
  }

  let currentSceneIdx = -1;

  function setStep(idx, caption) {
    RAIL_ITEMS.forEach((item, i) => item.classList.toggle("is-current", i === idx));
    CAPTION.textContent = caption;

    if (idx !== currentSceneIdx && SCENES[idx]) {
      currentSceneIdx = idx;
      const scene = SCENES[idx];
      if (reducedMotion.matches) {
        STORY_EYEBROW.textContent = scene.eyebrow;
        STORY_TITLE.textContent = scene.title;
        STORY_DESC.textContent = scene.desc;
      } else {
        STORY_COPY.classList.add("is-swapping");
        setTimeout(() => {
          STORY_EYEBROW.textContent = scene.eyebrow;
          STORY_TITLE.textContent = scene.title;
          STORY_DESC.textContent = scene.desc;
          STORY_COPY.classList.remove("is-swapping");
        }, 180);
      }
    }
  }

  function setActiveApp(appEl) {
    [APP_NOTES, APP_MESSAGES, APP_SAFARI, APP_CLIPPY].forEach((el) => {
      if (el === appEl) {
        el.classList.remove("is-exiting");
        el.classList.add("is-active");
      } else if (el.classList.contains("is-active")) {
        el.classList.remove("is-active");
        el.classList.add("is-exiting");
        setTimeout(() => el.classList.remove("is-exiting"), 450);
      }
    });
  }

  function resetStage() {
    STATUS_BAR.classList.remove("on-home");
    HOME_INDICATOR.classList.remove("is-on-home", "is-pressed");
    APP_VIEWPORT.classList.remove("is-swiping-home", "is-minimized", "is-launching-clippy");
    HOME_CLIPPY_APP.classList.remove("is-tapped", "is-spotlight");
    ISLAND.classList.remove("is-toasting");

    TARGET_NOTES.classList.remove("is-selected");
    TARGET_MESSAGES.classList.remove("is-selected");
    TARGET_SAFARI.classList.remove("is-selected");

    ALERT_BACKDROP.classList.remove("is-open");
    ALERT_COPY.classList.remove("is-pressed");

    CLIPPY_ROWS.forEach((row) => row.classList.remove("is-visible"));
    CLIPPY_FILTER.textContent = "All (0) ▾";

    HAND.classList.remove("is-visible", "is-pressing");
  }

  function moveHandToElement(el, offsetX = 0.5, offsetY = 0.5) {
    const rect = el.getBoundingClientRect();
    const layerRect = HAND_LAYER.getBoundingClientRect();
    const x = rect.left + rect.width * offsetX;
    const y = rect.top + rect.height * offsetY;
    const lx = x - layerRect.left;
    const ly = y - layerRect.top;
    HAND.style.transform = `translate3d(${lx.toFixed(1)}px, ${ly.toFixed(1)}px, 0) scale(1)`;
    HAND.classList.add("is-visible");
    return { x, y };
  }

  function moveHandOffscreen() {
    const rect = PHONE_SCREEN.getBoundingClientRect();
    const layerRect = HAND_LAYER.getBoundingClientRect();
    const lx = rect.right - layerRect.left + 48;
    const ly = rect.bottom - layerRect.top + 80;
    HAND.style.transform = `translate3d(${lx.toFixed(1)}px, ${ly.toFixed(1)}px, 0) scale(0.95)`;
    HAND.classList.remove("is-visible", "is-pressing");
  }

  function pulseRippleAt(screenClientX, screenClientY) {
    const screenRect = PHONE_SCREEN.getBoundingClientRect();
    const rx = screenClientX - screenRect.left;
    const ry = screenClientY - screenRect.top;
    RIPPLE.style.left = `${rx.toFixed(1)}px`;
    RIPPLE.style.top = `${ry.toFixed(1)}px`;
    RIPPLE.classList.remove("is-pulsing");
    void RIPPLE.offsetWidth;
    RIPPLE.classList.add("is-pulsing");
  }

  function openAlert(title, message) {
    ALERT_TITLE.textContent = title;
    ALERT_MSG.textContent = message;
    ALERT_COPY.classList.remove("is-pressed");
    ALERT_BACKDROP.classList.add("is-open");
  }

  async function performCopyAct({ token, appEl, targetEl, alertTitle, alertMsg, captionLongPress }) {
    setActiveApp(appEl);
    CAPTION.textContent = captionLongPress;
    if (!(await sleep(550, token))) return false;

    const pt = moveHandToElement(targetEl, 0.52, 0.55);
    if (!(await sleep(620, token))) return false;

    // Long-press feedback
    HAND.classList.add("is-pressing");
    pulseRippleAt(pt.x, pt.y);
    if (!(await sleep(420, token))) return false;
    targetEl.classList.add("is-selected");
    if (!(await sleep(360, token))) return false;

    // Pop iOS confirmation alert ("Do you want to copy?")
    openAlert(alertTitle, alertMsg);
    CAPTION.textContent = "Confirm Copy on the iPhone alert";
    HAND.classList.remove("is-pressing");
    if (!(await sleep(560, token))) return false;

    // Hand glides to "Copy" and taps it
    const copyPt = moveHandToElement(ALERT_COPY, 0.5, 0.52);
    if (!(await sleep(560, token))) return false;
    HAND.classList.add("is-pressing");
    ALERT_COPY.classList.add("is-pressed");
    pulseRippleAt(copyPt.x, copyPt.y);
    if (!(await sleep(260, token))) return false;

    HAND.classList.remove("is-pressing");
    ALERT_BACKDROP.classList.remove("is-open");
    targetEl.classList.remove("is-selected");
    ISLAND.classList.add("is-toasting");
    CAPTION.textContent = "Saved quietly to Clippy";
    if (!(await sleep(900, token))) return false;
    ISLAND.classList.remove("is-toasting");
    return true;
  }

  async function revealClippyInstant() {
    resetStage();
    setActiveApp(APP_CLIPPY);
    setStep(3, "Every copy waiting in Clippy");
    CLIPPY_ROWS.forEach((row) => row.classList.add("is-visible"));
    CLIPPY_FILTER.textContent = "All (3) ▾";
  }

  async function runMovie(startScene = 0) {
    runToken += 1;
    const token = runToken;
    resetStage();

    if (startScene <= 0) {
      setStep(0, "Long-press text in Notes");
      const ok = await performCopyAct({
        token,
        appEl: APP_NOTES,
        targetEl: TARGET_NOTES,
        alertTitle: "Copy to Clipboard?",
        alertMsg: "“Gate B14 · Boarding at 4:30 PM”",
        captionLongPress: "Long-press text in Notes",
      });
      if (!ok) return;
    }

    if (startScene <= 1) {
      setStep(1, "Switch to Messages & copy again");
      const ok = await performCopyAct({
        token,
        appEl: APP_MESSAGES,
        targetEl: TARGET_MESSAGES,
        alertTitle: "Copy to Clipboard?",
        alertMsg: "“Meet at the lobby at 3:15”",
        captionLongPress: "Long-press a message bubble",
      });
      if (!ok) return;
    }

    if (startScene <= 2) {
      setStep(2, "Switch to Safari & copy a link");
      const ok = await performCopyAct({
        token,
        appEl: APP_SAFARI,
        targetEl: TARGET_SAFARI,
        alertTitle: "Copy Link?",
        alertMsg: "github.com/abdulwarith001/clippy",
        captionLongPress: "Long-press a link in Safari",
      });
      if (!ok) return;
    }

    // Scene 4: Swipe up to Home Screen → tap Clippy → reveal all 3 clips
    setStep(3, "Swipe up to the Home Screen");
    if (startScene === 3) {
      setActiveApp(APP_SAFARI);
      if (!(await sleep(250, token))) return;
    }

    const barPt = moveHandToElement(HOME_INDICATOR, 0.5, 0.72);
    if (!(await sleep(580, token))) return;

    HAND.classList.add("is-pressing");
    HOME_INDICATOR.classList.add("is-pressed");
    pulseRippleAt(barPt.x, barPt.y);
    if (!(await sleep(180, token))) return;

    // Swipe upward
    const screenRect = PHONE_SCREEN.getBoundingClientRect();
    const layerRect = HAND_LAYER.getBoundingClientRect();
    HAND.style.transform = `translate3d(${(screenRect.left - layerRect.left + screenRect.width * 0.5).toFixed(1)}px, ${(screenRect.top - layerRect.top + screenRect.height * 0.56).toFixed(1)}px, 0) scale(0.98)`;
    APP_VIEWPORT.classList.add("is-swiping-home");
    STATUS_BAR.classList.add("on-home");
    HOME_INDICATOR.classList.add("is-on-home");
    if (!(await sleep(360, token))) return;

    APP_VIEWPORT.classList.add("is-minimized");
    HAND.classList.remove("is-pressing");
    HOME_INDICATOR.classList.remove("is-pressed");
    if (!(await sleep(460, token))) return;

    // Move hand to Clippy icon on Home Screen and tap
    CAPTION.textContent = "Tap Clippy to see everything saved";
    HOME_CLIPPY_APP.classList.add("is-spotlight");
    const appPt = moveHandToElement(HOME_CLIPPY_APP, 0.5, 0.42);
    if (!(await sleep(660, token))) return;

    HAND.classList.add("is-pressing");
    HOME_CLIPPY_APP.classList.add("is-tapped");
    pulseRippleAt(appPt.x, appPt.y);
    if (!(await sleep(220, token))) return;

    HAND.classList.remove("is-pressing");
    HOME_CLIPPY_APP.classList.remove("is-tapped", "is-spotlight");

    // Launch Clippy
    APP_VIEWPORT.classList.add("is-launching-clippy");
    setActiveApp(APP_CLIPPY);
    STATUS_BAR.classList.remove("on-home");
    HOME_INDICATOR.classList.remove("is-on-home");
    APP_VIEWPORT.classList.remove("is-swiping-home", "is-minimized");
    moveHandOffscreen();

    if (!(await sleep(480, token))) return;
    CAPTION.textContent = "All 3 copies saved — right inside Clippy";

    for (let i = 0; i < CLIPPY_ROWS.length; i++) {
      CLIPPY_ROWS[i].classList.add("is-visible");
      CLIPPY_FILTER.textContent = `All (${i + 1}) ▾`;
      if (!(await sleep(260, token))) return;
    }
  }

  /* =========================================================
     Playback Controls
     ========================================================= */
  PLAY_PAUSE_BTN.addEventListener("click", () => {
    isPaused = !isPaused;
    PLAY_PAUSE_BTN.classList.toggle("is-paused", isPaused);
    PLAY_PAUSE_BTN.setAttribute("aria-label", isPaused ? "Play" : "Pause");
    PLAY_PAUSE_LABEL.textContent = isPaused ? "Play" : "Pause";
    if (!isPaused && waitResolve) {
      const fn = waitResolve;
      waitResolve = null;
      fn();
    }
  });

  REPLAY_BTN.addEventListener("click", () => {
    isPaused = false;
    PLAY_PAUSE_BTN.classList.remove("is-paused");
    PLAY_PAUSE_BTN.setAttribute("aria-label", "Pause");
    PLAY_PAUSE_LABEL.textContent = "Pause";
    runMovie(0);
  });

  RAIL_ITEMS.forEach((item) => {
    item.addEventListener("click", () => {
      const sceneIdx = Number(item.dataset.jump || 0);
      isPaused = false;
      PLAY_PAUSE_BTN.classList.remove("is-paused");
      PLAY_PAUSE_BTN.setAttribute("aria-label", "Pause");
      PLAY_PAUSE_LABEL.textContent = "Pause";
      runMovie(sceneIdx);
    });
  });

  /* =========================================================
     Setup Tabs & Agent Prompt Copy Button
     ========================================================= */
  const TABS = Array.from(document.querySelectorAll('.tablist [role="tab"]'));
  const PANELS = Array.from(document.querySelectorAll('.setup-tabs [role="tabpanel"]'));

  function activateTab(nextTab, focusTab = false) {
    const targetPanelId = nextTab.getAttribute("aria-controls");
    TABS.forEach((tab) => {
      const isSelected = tab === nextTab;
      tab.setAttribute("aria-selected", String(isSelected));
      tab.tabIndex = isSelected ? 0 : -1;
    });
    PANELS.forEach((panel) => {
      panel.hidden = panel.id !== targetPanelId;
    });
    if (focusTab) nextTab.focus();
  }

  TABS.forEach((tab, idx) => {
    tab.addEventListener("click", () => activateTab(tab));
    tab.addEventListener("keydown", (event) => {
      if (event.key === "ArrowRight") {
        event.preventDefault();
        activateTab(TABS[(idx + 1) % TABS.length], true);
      } else if (event.key === "ArrowLeft") {
        event.preventDefault();
        activateTab(TABS[(idx - 1 + TABS.length) % TABS.length], true);
      }
    });
  });

  const COPY_BUTTONS = Array.from(document.querySelectorAll("[data-copy-target]"));
  const copyTimers = new WeakMap();

  COPY_BUTTONS.forEach((btn) => {
    const labelEl = btn.querySelector(".copy-btn-label");
    const defaultLabel = labelEl ? labelEl.textContent : "";

    btn.addEventListener("click", async () => {
      const targetId = btn.dataset.copyTarget;
      const statusId = btn.dataset.statusTarget;
      const sourceEl = targetId ? document.getElementById(targetId) : null;
      const statusEl = statusId ? document.getElementById(statusId) : null;
      const text = sourceEl ? sourceEl.textContent.trim() : "";
      if (!text) return;

      clearTimeout(copyTimers.get(btn));
      try {
        await navigator.clipboard.writeText(text);
        btn.classList.add("is-copied");
        if (labelEl) labelEl.textContent = "Copied";
        if (statusEl) statusEl.textContent = "Prompt copied — paste it into your AI agent.";
        const timer = setTimeout(() => {
          btn.classList.remove("is-copied");
          if (labelEl) labelEl.textContent = defaultLabel;
          if (statusEl) statusEl.textContent = "";
        }, 2200);
        copyTimers.set(btn, timer);
      } catch {
        if (statusEl) {
          statusEl.textContent = "Clipboard access was blocked — select and copy the prompt text manually.";
        }
      }
    });
  });

  /* =========================================================
     Boot
     ========================================================= */
  waitForPageReady().then(() => {
    if (reducedMotion.matches) {
      revealClippyInstant();
    } else {
      runMovie(0);
    }
  });
})();
