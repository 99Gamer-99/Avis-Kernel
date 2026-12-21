# Avis için donanım notları

Bu makinede gerçek donanımda denenmedi. QEMU i440fx, SeaBIOS,
tek x86-64 işlemci ve 128 MiB ile doğrudan Multiboot ve CD açılışı sınandı.
`make hardware-test` iki uygulamanın seri çıktısını ve 0xb8000
adresindeki 4000 baytı okur. PS/2 ABD tuş dizisi, Enter ve Backspace
desteklenir. Ek ölçümde `-serial none -vga std` ile iki açılışta da
seri aygıt olmadan aynı VGA içeriği okundu. BIOS'un metin modunu ve set 1 çevirisini hazırlaması gerekir.

`make disk-test` yalnızca projenin `build/` altındaki AD01, AD02 ve AD03 kalıplarını
birincil IDE master olarak bağlar. ATA PIO yoklamalıdır. QEMU PIIX
IDE'de IDENTIFY yanıtı 256 adet 16 bitlik sözcükle, veri sektörü ise
128 adet 32 bitlik sözcükle aktarılır. Her DRQ için 512 bayt taşınır.
Bu sürücü DMA kullanmaz. Diğer denetleyicilerde 32 bit PIO sınanmadı.
Gerçek makinede `avis-run disk` açılış seçeneğini kullanmayın.
ISO tanımı disk yazmayı etkinleştirmez.

`make net-test` QEMU'nun 00:05.0 konumundaki tek eski tip virtio-net
kartını kullanır. Kart için DMA halkaları çekirdekte ayrılır. Aygıtın
güvenilir olduğu varsayılır. IOMMU koruması yoktur. Yerel sınama sunucusu
127.0.0.1 üzerinde çalışır. [Giriş konsolu](LOGIN.md#internet-ve-curl)
aynı kartla QEMU kullanıcı ağı üzerinden internete çıkar.
[Ağ deneyi](TESTING.md) donanım uyumluluğu iddiası taşımaz.

## BIOS ile sanal CD açılışı

```sh
make iso
sha256sum build/avis.iso
make hardware-test
```

[Python yazıcısı](../tests/iso.py) yalnız standart kitaplığı kullanır.
El Torito kataloğu, [BIOS giriş kodu](../arch/x86_64/cdboot.S), çekirdek
ve `hello-static` aynı ISO 9660 kalıbındadır. GRUB ve xorriso gerekmez.
QEMU bu deneyde `-vga std -cdrom build/avis.iso -boot d` ile başlar.
Doğrudan çekirdek veya initrd verilmez. [Denetleyici](../tests/hardware.py)
seri kanaldaki AVIS ve Merhaba, 80×25 VGA hücreleri ve işlemcinin son
durumunu okur. Görüntüyü yeniden üretip her baytı karşılaştırır.

Ek QEMU denemesinde aynı ISO `pc-q35-11.1` ile de açıldı.
Kalıcı test i440fx modelini kullanır. Bu bir optik disk kalıbıdır. USB üzerinden açılış için hibrit bölüm
tablosu içermez. Gerçek BIOS, USB ve fiziksel disk denenmedi. UEFI,
Secure Boot, USB HID, IOMMU ve imzalı güncelleme desteklenmiyor.
