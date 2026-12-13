#include <stddef.h>
#include "kernel.h"

extern uint8_t image_start[], load_end[];
static _Alignas(16) uint8_t pool[4096];

uint32_t kernel_entry(uint32_t magic) {
    sl_u8 image = {image_start, (uintptr_t)load_end - (uintptr_t)image_start};
    sl_u8 storage = {pool, sizeof pool};
    goose_init(0, NULL);
    return avis_boot(magic, image, storage);
}
