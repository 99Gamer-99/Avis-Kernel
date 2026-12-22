# Avis-Kernel
This is a new kernel and its not linux, its not windows, but its goal is to run .exe files and linux apps, so what you call it "Avis"

**Current status**

`make console-login` ile [kalıcı tek hesaplı konsolu](docs/LOGIN.md) açın.
Yeni kalıpta giriş yaptıktan sonra `curl https://example.com/` ile gerçek bir HTTPS sayfası açabilirsiniz.
Eski diskler kendiliğinden güncellenmez. [Ağ ve disk aktarımı](docs/LOGIN.md#internet-ve-curl)
bölümündeki adımlar eski hesabı korur.
`make console-login-busybox` ayrı bir diskte Debian BusyBox kullanır.
Eski konsol ve sistem kalıpları hesap sormaz.

`make console` ile [metin konsolunu](docs/CONSOLE.md) açın.
`demo /tmp/selam` ve ardından `run /tmp/selam 42` yazarak ilk programı çalıştırın.
`make console-iso` geçici dosya sistemi kullanan `build/avis-console.iso` üretir.
`make console-linux` salt okunur Linux araçlarını, `make console-disk` ayrı
bir AD03 deneme diskini kullanır. Deneme diski `make clean` ile silinir.

**Tek dosyadan açılış** için `make system-image` ile 16 MiB boyutunda
`build/avis-system.img` üretin. `make console-system` bu kalıbı QEMU'da
geçici değişikliklerle açar. `cat /oku`, `run /selam 42` ve
`win /merhaba.exe` ile deneyin. Verileri saklamak için
[ayrı bir çalışma imajı](docs/CONSOLE.md#kalıcı-oturum) kullanın.
[Çevrimdışı kurtarma](docs/DISK_TOOLS.md#sistem-imajını-kurtarma) yeni dosya üretir.
[Dosya aktarımı](docs/DISK_TOOLS.md#dosya-aktarımı) için `make system-put` ve `make system-get` kullanılır.
`make console-tools` ise ayrı bir oturumda 18 yerel GNU aracını açar.

Avis x86-64 QEMU’da `hello-static` ve statik glibc ile bağlanan
`hello-libc` örneklerini çalıştırır. Aşama 3’e giriş yalnız bu ikinci örneği kapsar.
Windows hedefi seçili programlar, tüm Windows değil.
[Tehdit modeli](docs/THREAT_MODEL.md) · [Güvenlik durumu](docs/SECURITY.md)

Linux ve Avis’te `hello-static` yedi baytlık `Merhaba` yazar.
`hello-libc` sonuna bir satır sonu ekler. Her iki programda standart hata boştur. Argümansız çıkış kodu 0, `42` argümanıyla 42’dir. Seri konsol COM1’dir. VGA metin modu varsa aynı çıktı ekrana da yazılır.
[Paket durumu](docs/IMPLEMENTATION_STATUS.md) ve [QEMU donanım deneyleri](docs/HARDWARE.md)

AVFS profilinde süreç başına 32 tanıtıcı, 1024 baytlık yol ve 16 MiB
özel eşleme sınanır. `fork` ve `execve` ile dinamik ELF, AD02 ve AD03 deneme
disklerinden statik ELF çalıştırılabilir. Statik ELF ve yüklenen sayfa
toplamı ayrı ayrı en çok 16 MiB olabilir. AD03 dosyaları boş sektörlere
kadar büyür. [Disk aracı](docs/DISK_TOOLS.md) eski imajı korur ve yeni
bir AD03 dosyası oluşturur. Ağ deneyi yerel sunucuya UDP ve
iki eşzamanlı HTTP isteği gönderir. AppImage deneyi kendi ürettiğimiz
zlib ve XZ sıkıştırmalı Type 2 paketleri geçici belleğe çıkarır.
Genel Linux, Windows ve AppImage uygulama desteği henüz yok.

`make test` önce eski yedi hedefi, ardından dosya, bellek, süreç,
disk, ağ, PIE, VGA/PS/2, BIOS, AppImage, disk aracı, süreç kotası,
rastgelelik, tanıtıcı hakları, kimlik, izinler, yollar, salt okunur ortam,
adres yerleşimi, işlemci korumaları, kitaplıklar, aile kotaları, metin
konsolu, PE32+ örneği, iki işlemcide sayfa sayımı ve eşzamanlı yürütme, Linux komutları ve
sistem diski kurtarmasını sınar.
[32 hedefin kapsamı](docs/TESTING.md) ve [güvenlik durumu](docs/SECURITY.md)
ayrı belgelenmiştir. `make disk-tools-test` ve `make quota-test` ayrı
çalıştırılabilir. Örneğin `avis-run quota 600 80` her süreç için en çok
600 özel sayfa ve 80 zamanlayıcı kesmesi tanır. [Kota kullanımı](docs/ARCHITECTURE.md#süreç-kotaları)
`make iso` ile `build/avis.iso` oluşturulur. `make hardware-test` bu
kalıbı QEMU'da sanal CD olarak açar. Gerçek donanım denenmedi.
`make net-test` yalnız 127.0.0.1 üzerinde geçici sunucu açar.
`make wired-test` disk ve AVFS üzerinde TCP/UDP istemcilerini yerel sunucularla sınar.
`make internet-test` ayrıca gerçek DNS, HTTP, HTTPS ve süresi geçmiş sertifika denemeleri yapar.
İki yeni hedef de ilk derlemede [curl ve bağımlılıklarını](tools/build-curl.sh) indirir.
`make dynamic-probe` için [testte kullanılan glibc dosyaları](docs/TESTING.md)
ve PIE üreten bir GCC gerekir. Test verisi `build/` altında kalır.
`make disk-test` `build/` altında üretilen AD01, AD02 ve AD03 imajlarını kullanır.
Konsol varsayılan olarak iki sanal işlemciyle açılır. Tek işlemci için
`make AVIS_CPUS=1 console-login` kullanın. Gerçek disk bağlamayın.
`make cpu-parallel-test multi-lane-test thread-time-test` iki işlemcinin eşzamanlı
ilerlemesini, iş parçacıklarını ve zaman aşımlarını denetler. [Yük deneyi](docs/TESTING.md#yük-işlemci-ve-linux-çağrıları)
geçici disklerde çalışır.
`make win-test`, `make console-mixed` ve `make console-test` ayrıca llvm-mc,
llvm-dlltool ve lld-link gerektirir. [Karma oturumda](docs/CONSOLE.md)
`run /echo ilk`, `win /merhaba.exe` ve `run /echo son` aynı kabukta çalışır.

[Mimari ve çağrı kuralları](docs/ARCHITECTURE.md) · [Uyumluluk defteri](docs/COMPATIBILITY.md) · [Test rehberi](docs/TESTING.md) · [Yol haritası](docs/ROADMAP.md)

## İlk çekirdek derlemesi

Avis, x86-64 için statik bir Multiboot v1 ELF dosyası üretir. Çekirdek COM1 üzerinden `AVIS` yazar. İki Goose görevi kendi yığınlarında sırayla 1’den 5’e kadar sayar. Ardından zamanlayıcı iki çekirdek döngüsünü sırayla keser. Fiziksel sayfa testinden sonra iki yerleşik kullanıcı görevi ayrı adres alanlarında çalışır. Sekiz denemede A farklı bir erişim kuralını ihlal eder. Yalnız A durur, B ilerleyip çıkar ve çekirdek her seferinde 14 sayfayı geri alır.

## Derleme

Linux x86-64 üzerinde GCC, GNU binutils, GNU Make 4.3 veya üstü ve Goose gerekir. Testler ayrıca Python 3.10+, QEMU x86-64 ve GDB kullanır. Yerel karşılaştırma için statik `libc.a` ve GDB ile alt süreci izleme izni gerekir. Bu klasörde çalıştırın.

```sh
make clean && make && make test
```

- `make` ile Goose, `kernel.goose` ve modüllerinden `build/kernel.c` ve `build/kernel.h` üretir. GCC nesne dosyalarını derler. GNU ld iki imajı bağlar. Çekirdek, yığın ve mmap adreslerini çeşitlendiren Multiboot imajı `build/avis-aslr` dosyasıdır. `./avis-kernel` ve ISO, sabit adresli GDB tanı deneyleri içindir. [Yerleşim testi](tests/slides.py) için `make aslr-test` çalıştırılır.
- `make test` çekirdeği derler. Aynı ikili üzerinde `make check` ile `make boot-test` çalışır. Ayrıca `make abi-test` çağrı kurallarını ayrı bir ikilide, `make fault-test` ise hata yakalama davranışını geçici kopyalarda sınar.
- `make check` Goose testlerini ve Python 3 ile ELF yerleşimi, bağımsız bağlantı ve Multiboot başlığı kontrollerini çalıştırır. Geçersiz ELF başlık boyutunun ve bellekte bir baytlık yükleme bölgesi çakışmasının reddedildiğini de sınar.
- `make boot-test` aynı ikiliyi QEMU’da 128 MiB ile açar. Seri günlüğü, kesme kayıtlarını, belleği ve `CS64`, `RAX=0x41564953`, `HLT=1` değerlerini denetler. `pc-i440fx-11.1` ve `-cpu qemu64,+rdrand,+smep,+smap` gerekir. QEMU yolu için gerekirse `QEMU=/tam/yol/qemu-system-x86_64` ekleyin.
- `make entropy-test` rastgele veri alımını ve kaynak arızalarını sınar. RDRAND kapalıysa çekirdek ilk C çağrısından önce `0xe402` ile durur.
- `make test` içinde çalışan `make memory-test` 128 MiB, 512 MiB, 1 GiB, 4 GiB, 8 GiB ve 128 MiB + 2 MiB modülle açılışı sınar.
- `make security-test` çekirdek hatalarını, derleme korumalarını ve geçici kopyalarda kaldırılan önlemleri sınar. Bu hedef de `make test` içinde çalışır.
- `make app-test` örnek programı üretir, Linux ile aynı dosyayı Avis’te çalıştırır. Hata kodlarını, sayfa izinlerini, hatalı girdileri ve [bozma denemelerini](docs/TESTING.md) sınar. `make test` bu hedefi de çağırır.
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

- `arch/x86_64/boot.S` ve `kernel.ld` koruma sayfaları hariç ilk 2 MiB belleği aynı fiziksel adreslere eşler ve 24 KiB açılış yığını kurar. `entry.c`, Goose'u başlatıp `avis_boot` işlevine geçer.
- `avis_runtime.h` gerekli Goose çalışma zamanı işlevlerini sağlar. C başlıkları derleme sırasında gerekir. Son ikili libc ya da işletim sistemi gerektirmez. Goose için dinamik veri yığını sınırı sıfırdır. Başlangıçta tek bir 128 baytlık tanımlayıcı için statik alan kullanılır. Goose sürümü değişirse bu arayüz yeniden doğrulanmalıdır.
- `src/memory.goose` iki 8 KiB yığın ve aradaki eşlenmemiş 8 KiB için 24 KiB alandan 16 bayt hizalı alan ayırır. `src/pages.goose` Multiboot haritasına göre 4 GiB üzeri dahil fiziksel çerçeveleri yönetir. Adres kapsamı işlemci genişliği ve 1 TiB ile sınırlıdır. `src/scheduler.goose` dört yuvalı sıra tutar. Zorunlu geçiş ve kullanıcı yalıtımı ayrı deneylerdir. Kullanıcı iş parçacıkları iki işlemcide çalışabilir. Çekirdek verilerini yalnız başlatan işlemci değiştirir.
- `src/format/` ELF32/ELF64 (little-endian) ve PE32/PE32+ başlıklarını tanır. Uygulama yükleme ayrı bir yoldadır. `src/loader.goose` statik ELF64 ve dosya sistemli profillerde PIE kabul eder. `src/syscall.goose` [sınırlı Linux çağrılarını](docs/ARCHITECTURE.md) işler. Gerçek donanım ve sonraki aşamaların güvenlik kontrolleri bu testlere dahil değildir.

## Başvuru

[Goose C çıktısı](https://github.com/aardappel/goose/blob/a8de9df3d36157418a26f452685d1fafa400ff59/docs/command_line.md) · [Multiboot v1](https://allstar.jhuapl.edu/repo/p4/i386/multiboot/doc/html/Specification.html) · [ELF başlığı](https://gabi.xinuos.com/v42/elf/02-eheader.html) · [PE biçimi](https://learn.microsoft.com/en-us/windows/win32/debug/pe-format)
