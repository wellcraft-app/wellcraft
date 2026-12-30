#ifndef WELLCRAFT_CORE_H
#define WELLCRAFT_CORE_H
#include <stdint.h>

typedef struct {
    uint32_t repetitions;
    uint32_t load_kg;
} WellCraftSet;

uint32_t wellcraft_demo_set_count(void);
// An out-of-range index returns {0, 0}.
WellCraftSet wellcraft_demo_set(uint32_t index);
uint64_t wellcraft_demo_volume_kg(void);

// Interfaccia a comandi del nucleo (core/src/lib.rs).
// wc_open: 0 se l'archivio è aperto, -2 se viene da una versione più recente, -1 per ogni altro errore.
int32_t wc_open(const char *path);
// wc_call: richiesta {"cmd":"area.comando","args":{…}} → risposta JSON da liberare con wc_free.
char *wc_call(const char *request);
void wc_free(char *s);
#endif
