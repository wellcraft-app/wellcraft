// Il filo dell'audio: riunisce i campioni del microfono a pezzi da 64 ms e li passa alla pagina. Non conserva niente.
registerProcessor("ascolto", class extends AudioWorkletProcessor {
  b = new Float32Array(1024); n = 0;
  process([ingresso]) {
    const c = ingresso[0]; if (!c) return true;
    for (const v of c) { this.b[this.n++] = v; if (this.n === 1024) { this.port.postMessage(this.b, [this.b.buffer]); this.b = new Float32Array(1024); this.n = 0; } }
    return true;
  }
});
