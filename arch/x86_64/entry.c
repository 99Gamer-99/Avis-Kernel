#include <stddef.h>
#include "kernel.h"

extern uint8_t image_start[], load_end[], bss_end[];
extern const uint64_t boot_info;
extern volatile uint8_t goose_active;
extern void context_switch(uint64_t *old_sp, uint64_t new_sp);
extern uint32_t irq_probe(void);
extern uint32_t preempt_probe(void);
extern uint32_t vm_init(void);
extern void user_dispatch(void);
static _Alignas(16) uint8_t pool[2 * 8192];
static uint8_t page_state[512 * 1024 / 4];

uint32_t kernel_entry(uint32_t magic) {
    sl_u8 image = {image_start, (uintptr_t)load_end - (uintptr_t)image_start};
    sl_u8 storage = {pool, sizeof pool};
    goose_init(0, NULL);
    /* The Goose host must leave one export before entering another.
     * Keep boot_sp alive on this stack until the tasks switch back. */
    uint64_t boot_sp = 0, first_sp = 0;
    uint32_t error = avis_boot(magic, image, storage, &boot_sp, &first_sp);
    if (error) return error;
    context_switch(&boot_sp, first_sp);
    uint32_t result = avis_finish(storage);
    if (result != 0x41564953) return result;
    error = irq_probe();
    if (error) return error;
    error = preempt_probe();
    if (error) return error;
    /* Supply bounded Goose slices for the identity map and PFN metadata. */
    sl_u8 low = {(uint8_t *)0x500, 0x200000 - 0x500};
    sl_u8 pages = {page_state, sizeof page_state};
    /* IF stays clear here. Guard synchronous faults as well as IRQs. */
    goose_active = 1;
    error = avis_pages(low, boot_info, (uintptr_t)bss_end, pages);
    goose_active = 0;
    if (error) return error;
    error = vm_init();
    if (error) return error;
    /* Never dispatch another export from within a live Goose call. */
    goose_active = 1;
    error = avis_prepare_users(pages);
    goose_active = 0;
    while (!error) {
        user_dispatch();
        goose_active = 1;
        error = avis_reap(pages);
        goose_active = 0;
    }
    if (error != 1) return error;
    return result;
}
