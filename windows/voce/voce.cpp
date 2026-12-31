// Trascrive un pezzo di voce e finisce. Dallo standard input: lingua, frase d'esempio e percorso del modello, una riga ciascuno in UTF-8;
// poi l'audio, 16 bit mono a 16 kHz, fino alla fine. Sullo standard output il testo. Niente file scritti, niente rete.
#include "whisper.h"
#include <algorithm>
#include <cstdint>
#include <cstdio>
#include <iostream>
#include <iterator>
#include <string>
#include <thread>
#include <vector>
#ifdef _WIN32
#define NOMINMAX
#include <fcntl.h>
#include <io.h>
#include <windows.h>
#include <werapi.h>
#endif

int main() {
#ifdef _WIN32
    // Dentro c'è la voce della persona: se il programma cade, la memoria non va a Microsoft.
    if (HMODULE m = LoadLibraryExW(L"wer.dll", nullptr, LOAD_LIBRARY_SEARCH_SYSTEM32)) {
        using F = HRESULT(WINAPI *)(DWORD);
        if (F f = reinterpret_cast<F>(reinterpret_cast<void *>(GetProcAddress(m, "WerSetFlags")))) f(1 /* WER_FAULT_REPORTING_FLAG_NOHEAP */);
    }
    SetErrorMode(SEM_FAILCRITICALERRORS | SEM_NOGPFAULTERRORBOX);
    _setmode(_fileno(stdin), _O_BINARY);
    _setmode(_fileno(stdout), _O_BINARY);
#endif
    std::ios::sync_with_stdio(false);
    std::string lang, example, model;
    if (!std::getline(std::cin, lang) || !std::getline(std::cin, example) || !std::getline(std::cin, model)) return 2;
    std::vector<char> raw((std::istreambuf_iterator<char>(std::cin)), std::istreambuf_iterator<char>());
    std::vector<float> pcm(raw.size() / 2);
    for (size_t i = 0; i < pcm.size(); i++) pcm[i] = int16_t(uint8_t(raw[2 * i]) | uint8_t(raw[2 * i + 1]) << 8) / 32768.0f;
    if (pcm.size() < WHISPER_SAMPLE_RATE + 1600) pcm.resize(WHISPER_SAMPLE_RATE + 1600);   // sotto un secondo il modello non risponde

    whisper_log_set([](enum ggml_log_level, const char *, void *) {}, nullptr);
    auto cp = whisper_context_default_params();
    cp.use_gpu = false;
    whisper_context *c = whisper_init_from_file_with_params(model.c_str(), cp);
    if (!c) return 3;
    auto p = whisper_full_default_params(WHISPER_SAMPLING_GREEDY);
    const int cores = std::max(1u, std::thread::hardware_concurrency());
    p.n_threads = std::min(8, cores > 4 ? cores / 2 : cores);
    p.language = lang.c_str();
    p.initial_prompt = example.c_str();
    p.no_context = true;
    p.no_timestamps = true;
    p.suppress_nst = true;
    p.greedy.best_of = 1;
    p.temperature_inc = 0.4f;
    p.print_progress = p.print_realtime = p.print_timestamps = p.print_special = false;
    // Guarda solo quanto è lungo il pezzo, non sempre trenta secondi: su un portatile di qualche anno fa è due o tre volte più svelto.
    p.audio_ctx = std::min(1500, std::max(512, int(pcm.size() / (WHISPER_SAMPLE_RATE / 50)) + 64));
    if (whisper_full(c, p, pcm.data(), int(pcm.size())) != 0) return 4;
    std::string out;
    for (int i = 0; i < whisper_full_n_segments(c); i++) {
        if (whisper_full_get_segment_no_speech_prob(c, i) < 0.6f) out += whisper_full_get_segment_text(c, i);
    }
    std::fwrite(out.data(), 1, out.size(), stdout);
    std::fflush(stdout);
    whisper_free(c);
    return 0;
}
