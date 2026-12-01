(() => {
  const ORIGINAL_TEXT =
    "pls check the auth_token refresh bug in MR!482 before we ship today, thanks";

  // Precomputed word-level diff segments for the interactive Refine HUD demo.
  // Protected spans (auth_token, MR!482) are preserved verbatim in every tone.
  const TONE_DATA = {
    casual: {
      clean:
        "Could you take a quick look at the auth_token refresh bug in MR!482 before we ship today? Thanks!",
      segments: [
        { type: "delete", text: "pls check" },
        { type: "insert", text: "Could you take a quick look at" },
        { type: "equal", text: " the auth_token refresh bug in MR!482 before we ship today" },
        { type: "delete", text: ", thanks" },
        { type: "insert", text: "? Thanks!" },
      ],
    },
    technical: {
      clean:
        "Please review the auth_token refresh bug in MR!482 before today's release. Thanks.",
      segments: [
        { type: "delete", text: "pls check" },
        { type: "insert", text: "Please review" },
        { type: "equal", text: " the auth_token refresh bug in MR!482 before " },
        { type: "delete", text: "we ship today, thanks" },
        { type: "insert", text: "today's release. Thanks." },
      ],
    },
    formal: {
      clean:
        "Please review the auth_token refresh issue in MR!482 prior to today's release. Thank you.",
      segments: [
        { type: "delete", text: "pls check" },
        { type: "insert", text: "Please review" },
        { type: "equal", text: " the auth_token refresh " },
        { type: "delete", text: "bug" },
        { type: "insert", text: "issue" },
        { type: "equal", text: " in MR!482 " },
        { type: "delete", text: "before we ship today, thanks" },
        { type: "insert", text: "prior to today's release. Thank you." },
      ],
    },
  };

  const DIFF_MODES = [
    { id: "full", label: "完整" },
    { id: "inserts", label: "新增" },
    { id: "clean", label: "纯净" },
  ];

  let currentTone = "technical";
  let diffIndex = 0;
  let toastTimer = null;

  const hudOutput = document.getElementById("hudOutput");
  const diffToggle = document.getElementById("diffToggle");
  const adoptBtn = document.getElementById("adoptBtn");
  const microToast = document.getElementById("microToast");
  const hostMessage = document.getElementById("hostMessage");
  const resetDemoBtn = document.getElementById("resetDemoBtn");
  const toneButtons = Array.from(document.querySelectorAll(".tone-pill"));

  function escapeHTML(str) {
    return str
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;");
  }

  function renderHUD() {
    const data = TONE_DATA[currentTone];
    const mode = DIFF_MODES[diffIndex];

    if (mode.id === "clean") {
      hudOutput.textContent = data.clean;
    } else {
      const html = data.segments
        .map((seg) => {
          const safe = escapeHTML(seg.text);
          if (seg.type === "equal") return safe;
          if (seg.type === "insert") return `<span class="diff-insert">${safe}</span>`;
          if (seg.type === "delete") {
            return mode.id === "full" ? `<span class="diff-delete">${safe}</span>` : "";
          }
          return safe;
        })
        .join("");
      hudOutput.innerHTML = html;
    }

    diffToggle.textContent = mode.label;
    diffToggle.classList.toggle("is-active", mode.id !== "clean");

    toneButtons.forEach((btn) => {
      const selected = btn.dataset.tone === currentTone;
      btn.classList.toggle("is-selected", selected);
      btn.setAttribute("aria-selected", String(selected));
    });
  }

  toneButtons.forEach((btn) => {
    btn.addEventListener("click", () => {
      currentTone = btn.dataset.tone;
      renderHUD();
    });
  });

  diffToggle.addEventListener("click", () => {
    diffIndex = (diffIndex + 1) % DIFF_MODES.length;
    renderHUD();
  });

  adoptBtn.addEventListener("click", () => {
    const polished = TONE_DATA[currentTone].clean;
    hostMessage.textContent = polished;
    resetDemoBtn.hidden = false;

    microToast.hidden = false;
    clearTimeout(toastTimer);
    toastTimer = setTimeout(() => {
      microToast.hidden = true;
    }, 1200);
  });

  resetDemoBtn.addEventListener("click", () => {
    hostMessage.innerHTML = `<mark class="selection-highlight">${escapeHTML(ORIGINAL_TEXT)}</mark>`;
    resetDemoBtn.hidden = true;
  });

  renderHUD();

  // Download TODO handler
  const downloadToast = document.getElementById("downloadToast");
  const closeToastBtn = document.getElementById("closeToastBtn");
  let downloadToastTimer = null;

  function showDownloadTodoToast() {
    downloadToast.hidden = false;
    clearTimeout(downloadToastTimer);
    downloadToastTimer = setTimeout(() => {
      downloadToast.hidden = true;
    }, 4500);
  }

  document.querySelectorAll("[data-download-trigger]").forEach((el) => {
    el.addEventListener("click", (event) => {
      if (el.dataset.downloadUrl === "TODO") {
        if (el.getAttribute("href") === "#download-todo") {
          event.preventDefault();
        }
        showDownloadTodoToast();
      }
    });
  });

  closeToastBtn.addEventListener("click", () => {
    downloadToast.hidden = true;
  });

  // Copy local install command
  const copyCmdBtn = document.getElementById("copyCmdBtn");
  const installCmd = document.getElementById("installCmd");
  copyCmdBtn.addEventListener("click", async () => {
    try {
      await navigator.clipboard.writeText(installCmd.textContent.trim());
      copyCmdBtn.textContent = "已复制";
      setTimeout(() => {
        copyCmdBtn.textContent = "复制命令";
      }, 1500);
    } catch {
      copyCmdBtn.textContent = "请手动复制";
    }
  });

  // Theme toggle (Auto -> Light -> Dark)
  const themeToggle = document.getElementById("themeToggle");
  const themeIcon = document.getElementById("themeIcon");
  const THEMES = ["auto", "light", "dark"];
  let themeIndex = 0;

  function applyTheme() {
    const mode = THEMES[themeIndex];
    if (mode === "auto") {
      document.documentElement.removeAttribute("data-theme");
      themeIcon.textContent = "◐";
      themeToggle.title = "外观：跟随系统";
    } else if (mode === "light") {
      document.documentElement.setAttribute("data-theme", "light");
      themeIcon.textContent = "☀";
      themeToggle.title = "外观：浅色";
    } else {
      document.documentElement.setAttribute("data-theme", "dark");
      themeIcon.textContent = "☾";
      themeToggle.title = "外观：深色";
    }
  }

  themeToggle.addEventListener("click", () => {
    themeIndex = (themeIndex + 1) % THEMES.length;
    applyTheme();
  });

  applyTheme();
})();
