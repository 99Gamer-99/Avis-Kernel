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
extern uint8_t kernel_pt[];
extern uint8_t proc_store[19 * 36864 + 289 * 512];
extern void app_run(const uint64_t *launch);
extern uint8_t pool[8192 + 16384];  /* Guard gap is never dereferenced. */
extern uint8_t page_state[];
extern uint64_t page_count;

uint32_t kernel_entry(uint32_t magic) {
    sl_u8 image = {image_start, (uintptr_t)load_end - (uintptr_t)image_start};
    sl_u8 storage = {pool, sizeof pool};
    uint32_t error = vm_init();
    if (error) return error;
    goose_init(0, NULL);
    /* The Goose host must leave one export before entering another.
     * Keep boot_sp alive on this stack until the tasks switch back. */
    uint64_t boot_sp = 0, first_sp = 0;
    error = avis_boot(magic, image, storage, &boot_sp, &first_sp);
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

    /* IF stays clear here. Guard synchronous faults as well as IRQs. */
    goose_active = 1;
    page_count = avis_layout(low, boot_info, (uintptr_t)bss_end);
    sl_u8 pages = {page_state, page_count};
    error = avis_pages(low, boot_info, (uintptr_t)bss_end, pages);
    goose_active = 0;
    if (error) return error;
    /* Never dispatch another export from within a live Goose call. */
    goose_active = 1;
    error = avis_prepare_users(pages, (uintptr_t)page_state);
    goose_active = 0;
    while (!error) {
        user_dispatch();
        goose_active = 1;
        error = avis_reap(pages);
        goose_active = 0;
    }
    if (error != 1) return error;
    /* Supply the fixed supervisor window and leave each Goose export
     * before the next hardware transition. Goose owns parsing and policy. */
    sl_u8 window = {(uint8_t *)0x200000, 0x15800000};
    /* ABI bridge only. Goose validates the physical extent before mapping
     * this read-only host alias and closes it before returning. */
    sl_u8 module = {(uint8_t *)0x12000000, 0x1200000};
    uint64_t launch[5] = {0, 0, 0, (uintptr_t)kernel_pt};
    for (;;) {
        goose_active = 1;
        error = avis_load(low, pages, window, (sl_u64){launch, 5}, module);
        goose_active = 0;
        if (!error) break;
        if (error == 2) continue;
        if (error != 1) return error;
        app_run(launch);
        goose_active = 1;
        error = avis_release(pages, (sl_u8){(uint8_t *)0x200000, 0x15800000},
                             (sl_u8){proc_store, sizeof proc_store});
        goose_active = 0;
        if (error) return error;
    }
    return result;
}
