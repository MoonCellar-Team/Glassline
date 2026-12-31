// Браузер (W1): до кода Emscripten — и на странице, и в воркерах потоков. Стек ошибки wasm — длиннее десяти кадров
Error.stackTraceLimit = 64;
// Ошибка в воркере (кадр, поток программы) доходит до страницы одной строкой — стек печатает сам воркер
if (typeof window === "undefined") {
  self.addEventListener("error", (e) => console.warn("worker error: " + (e.error && e.error.stack ? e.error.stack : e.message)));
}

// Звук (W2). SDL2 2.32 (порт Emscripten) спрашивает частоту AudioContext обычным EM_ASM — в воркере программы, где
// его объекта SDL2 нет (создаёт его главный поток страницы), и падает. Частота — одна везде: контекст страницы
// создаётся с 48 000 Гц, а воркеру SDL2 отвечаем ею же
var medecompAudioRate = 48000;
if (typeof window === "undefined") {
  Module["SDL2"] = Module["SDL2"] || { audioContext: { sampleRate: medecompAudioRate } };
} else if (typeof AudioContext !== "undefined") {
  const PageAudioContext = AudioContext;
  window.AudioContext = class extends PageAudioContext {
    constructor(options) { super(Object.assign({ sampleRate: medecompAudioRate }, options)); }
  };
}

// Частота экрана (W26, Glassline issue #23). SDL2 в Emscripten сообщает единственному режиму refresh_rate = 0,
// и лаунчер показывал 60 Гц даже на 120/144. Браузер частоту не отдаёт, но кадры идут по requestAnimationFrame —
// меряем интервалы на странице (в воркере кадров нет) и отдаём медиану по запросу из C++.
if (typeof window !== "undefined") {
  const intervals = [];
  let previous = 0;
  let running = false;
  const sample = (now) => {
    if (Module["medecompInLauncher"] === false) {
      running = false;
      previous = 0;
      return;
    }
    if (previous) {
      const ms = now - previous;
      if (ms > 100) intervals.length = 0;  // вкладку скрывали или сменили монитор — старые кадры не в счёт
      else if (ms > 1) {
        intervals.push(ms);
        if (intervals.length > 60) intervals.shift();
      }
    }
    previous = now;
    requestAnimationFrame(sample);
  };
  const start = () => {
    if (running || Module["medecompInLauncher"] === false) return;
    running = true;
    previous = 0;
    requestAnimationFrame(sample);
  };
  start();
  Module["medecompDisplayHz"] = () => {
    start();
    if (intervals.length < 2) return 0;
    const sorted = intervals.slice().sort((a, b) => a - b);
    // Среднее вокруг медианы (±25%): отсекает выбросы и усредняет 1 мс квантование Safari/Firefox
    const med = sorted[sorted.length >> 1];
    let sum = 0, count = 0;
    for (let i = 0; i < sorted.length; i++) {
      if (sorted[i] >= med * 0.75 && sorted[i] <= med * 1.25) { sum += sorted[i]; count++; }
    }
    const ms = count > 0 ? sum / count : med;
    const hz = Math.round(1000 / ms);
    return hz >= 20 && hz <= 500 ? hz : 0;
  };
}
