# Avis-Kernel
This is a new kernel and its not linux, its not windows but you can use .exe files and linux apps so what you call it "Avis"

**Current status**

Linux and Windows application support is a project goal. This build recognizes ELF and PE headers but cannot run applications yet.

## İlk çekirdek derlemesi

Goose ile yazılan bu ilk çekirdek x86-64 için statik bir Multiboot v1 ELF dosyası üretir. Açılışta kendi ELF başlığını kontrol eder, ilk görev için yığın ayırır, görevi seçer ve kesmeler kapalıyken işlemciyi beklemeye alır. Ekrana çıktı vermez.

## Derleme

Linux x86-64 üzerinde GCC, GNU binutils, GNU Make 4.3 veya üstü ve Goose gerekir. Bu klasörde çalıştırın.

```sh
make
make check
make boot-test
```

- `make` ile Goose, `kernel.goose` ve modüllerinden `build/kernel.c` ve `build/kernel.h` üretir. GCC nesne dosyalarını derler. GNU ld bunları `./avis-kernel` dosyasında birleştirir.
- `make check` Goose testlerini ve Python 3 ile ELF yerleşimi, bağımsız bağlantı ve Multiboot başlığı kontrollerini çalıştırır.
- `make boot-test` aynı ikiliyi QEMU’da açar. 64 bit mod, `RAX=0x41564953` (AVIS) ve `HLT=1` birlikte görülürse test geçer. QEMU yolu için gerekirse `QEMU=/tam/yol/qemu-system-x86_64` ekleyin.
- `make clean` derleme çıktılarını temizler. Çekirdek, Linux kabuğundan doğrudan çalıştırılmaz.

## Goose kurulumu

Varsayılan derleyici `../goose/build/goose` yolundadır. Başka bir kurulum için `make GOOSE=/tam/yol/goose` kullanın. Yeni bir ortamda proje klasöründeyken CMake 3.27 veya üstü ve C++20 derleyicisiyle test edilen sürümü hazırlayabilirsiniz.

```sh
git clone https://github.com/aardappel/goose.git ../goose
git -C ../goose checkout --detach a8de9df3d36157418a26f452685d1fafa400ff59
cmake -S ../goose -B ../goose/build -DCMAKE_BUILD_TYPE=Release
cmake --build ../goose/build --parallel
```

## Sınırlar

- `arch/x86_64/boot.S` ve `kernel.ld` ilk 2 MiB belleği aynı fiziksel adreslere eşler ve 8 KiB açılış yığını kurar. `entry.c`, Goose'u başlatıp `avis_boot` işlevine geçer.
- `avis_runtime.h` gerekli Goose çalışma zamanı işlevlerini sağlar. C başlıkları derleme sırasında gerekir. Son ikili libc ya da işletim sistemi gerektirmez. Goose için dinamik veri yığını sınırı sıfırdır. Başlangıçta tek bir 128 baytlık tanımlayıcı için statik alan kullanılır. Goose sürümü değişirse bu arayüz yeniden doğrulanmalıdır.
- `src/memory.goose` 4 KiB sabit havuzdan 16 bayt hizalı alan ayırır. `src/scheduler.goose` dört yuvalı görev sırası tutar ve güncelleme sırasında seçimi durdurur. Henüz bağlam değişimi, kesme tabanlı zamanlama veya çok işlemcili kilitleme yoktur.
- `src/format/` ELF32/ELF64 (little-endian) ve PE32/PE32+ başlıklarını tanır. Dosya yükleme, Linux sistem çağrıları ve Windows uygulama desteği henüz yoktur. Bu aşamanın dışında kalan arayüz ve güvenlik katmanı eklenmedi.

## Başvuru

[Goose C çıktısı](https://github.com/aardappel/goose/blob/a8de9df3d36157418a26f452685d1fafa400ff59/docs/command_line.md) · [Multiboot v1](https://allstar.jhuapl.edu/repo/p4/i386/multiboot/doc/html/Specification.html) · [ELF başlığı](https://gabi.xinuos.com/v42/elf/02-eheader.html) · [PE biçimi](https://learn.microsoft.com/en-us/windows/win32/debug/pe-format)
