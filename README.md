# Avis-Kernel
This is a new kernel and its not linux, its not windows, but its goal is to run .exe files and linux apps, so what you call it "Avis"

**Current status**

Linux and Windows application support is a project goal, not a working feature. This build recognizes ELF and PE headers but cannot run applications yet.

[Mimari ve çağrı kuralları](docs/ARCHITECTURE.md) · [Uyumluluk defteri](docs/COMPATIBILITY.md) · [Test rehberi](docs/TESTING.md) · [Yol haritası](docs/ROADMAP.md)

## İlk çekirdek derlemesi

Avis, x86-64 için statik bir Multiboot v1 ELF dosyası üretir. Çekirdek COM1 üzerinden `AVIS` yazar. İki Goose görevi kendi yığınlarında sırayla 1’den 5’e kadar sayar. Ardından zamanlayıcı iki çekirdek döngüsünü sırayla keser. Fiziksel sayfa testinden sonra iki yerleşik kullanıcı görevi ayrı adres alanlarında çalışır. A’nın koduna yazması yalnız A’yı durdurur. B ilerleyip çıkar ve çekirdek 14 sayfayı geri alır.

## Derleme

Linux x86-64 üzerinde GCC, GNU binutils, GNU Make 4.3 veya üstü ve Goose gerekir. Testler ayrıca Python 3, QEMU x86-64 ve GDB kullanır. GDB yalnız test makinesinde çalışır. Bu klasörde çalıştırın.

```sh
make clean && make && make test
```

- `make` ile Goose, `kernel.goose` ve modüllerinden `build/kernel.c` ve `build/kernel.h` üretir. GCC nesne dosyalarını derler. GNU ld bunları `./avis-kernel` dosyasında birleştirir.
- `make test` çekirdeği derler. Aynı ikili üzerinde `make check` ile `make boot-test` çalışır. Ayrıca `make abi-test` çağrı kurallarını ayrı bir ikilide, `make fault-test` ise hata yakalama davranışını geçici kopyalarda sınar.
- `make check` Goose testlerini ve Python 3 ile ELF yerleşimi, bağımsız bağlantı ve Multiboot başlığı kontrollerini çalıştırır. Geçersiz ELF başlık boyutunun ve bellekte bir baytlık yükleme bölgesi çakışmasının reddedildiğini de sınar.
- `make boot-test` aynı ikiliyi QEMU’da 128 MiB ile açar. Seri günlüğü, kesme kayıtlarını, belleği ve `CS64`, `RAX=0x41564953`, `HLT=1` değerlerini denetler. `pc-i440fx-11.1` profili gerekir. QEMU yolu için gerekirse `QEMU=/tam/yol/qemu-system-x86_64` ekleyin.
- `make test` içinde çalışan `make memory-test` ayrıca 512 MiB ve 128 MiB + 2 MiB modül ile aynı açılışı sınar.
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
- `src/memory.goose` 16 KiB sabit havuzdan 16 bayt hizalı alan ayırır. `src/pages.goose` ilk 512 MiB içindeki kullanılabilir fiziksel çerçeveleri yönetir. `src/scheduler.goose` dört yuvalı sıra tutar. Zorunlu geçiş ve kullanıcı yalıtımı ayrı deneylerdir. Çok işlemcili kilitleme henüz yoktur.
- `src/format/` ELF32/ELF64 (little-endian) ve PE32/PE32+ başlıklarını tanır. Dosya yükleme, Linux sistem çağrıları ve Windows uygulama desteği henüz yoktur. Bu aşamanın dışında kalan arayüz ve güvenlik katmanı eklenmedi.

## Başvuru

[Goose C çıktısı](https://github.com/aardappel/goose/blob/a8de9df3d36157418a26f452685d1fafa400ff59/docs/command_line.md) · [Multiboot v1](https://allstar.jhuapl.edu/repo/p4/i386/multiboot/doc/html/Specification.html) · [ELF başlığı](https://gabi.xinuos.com/v42/elf/02-eheader.html) · [PE biçimi](https://learn.microsoft.com/en-us/windows/win32/debug/pe-format)
