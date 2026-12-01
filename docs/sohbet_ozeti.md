# Sohbet Özeti: Pil Log, Pil, Buds4 ve Sistem Analizi

**Cihaz:** Samsung Galaxy S24 FE (SM-S721B), Android 17 / One UI 9.5
**Kulaklık:** Galaxy Buds4 (SM-R540, yazılım AZA4) · **Saat:** Galaxy Watch8
**Tarih aralığı:** 26 Kasım – 1 Aralık 2026

---

## 1. Pil Log uygulaması (com.eymen.pillog)

Arayüzü olmayan, arka planda çalışan bir kayıt uygulaması. Şu an v1.8.

**Ne kaydediyor**
- **`pil_log_YYYY-MM-DD.txt`**, saatte bir eklenir:
  - Sistem uygulamaları dahil tüm uygulamaların pil ve işlemci kullanımı
  - Hangi uygulamaların çalıştığı
  - Ses bilgisi
  - Hatalar
- **`bt_log_YYYY-MM-DD.txt`**:
  - Bluetooth bağlanma, kopma, eşleşme, kulaklık pil seviyesi ve LE Audio/A2DP olayları **anında** yazılır.
  - Saatte bir de Bluetooth yığını özeti eklenir.
- Her gün **10:00**'da bildirim gelir ve yeni dosya başlar.
  - Güncel dosyalar `Download/PilLog/` klasöründe durur.
  - Eskileri `Download/PilLog/log/` klasörüne taşınır.

**Nasıl çalışıyor**
- Saatlik kayıt JobScheduler ile yapılıyor. Blok 10 dakika kadar gecikebilir. Gece Doze modunda birkaç saat atlanabilir, ama atlanan aralığın tüketimi bir sonraki bloğa eklenir.
- Uygulama son uygulamalardan kapatılsa da kayıt durmaz. Telefon yeniden başlayınca kendiliğinden tekrar başlar.

**Gerekli adb izinleri** (bir kez verilir):
```
adb shell pm grant com.eymen.pillog android.permission.DUMP
adb shell pm grant com.eymen.pillog android.permission.PACKAGE_USAGE_STATS
adb shell pm grant com.eymen.pillog android.permission.INTERACT_ACROSS_USERS
```
- `INTERACT_ACROSS_USERS` izni Güvenli Klasör (kullanıcı 150) nedeniyle gerekli.
- Bu iznin verildiği henüz sonraki loglarda doğrulanmadı.

**Kaynak kod:** `jynaris/eymen` deposu, `claude/apk-system-resource-monitor-1shykw` dalı.

---

## 2. Pil tüketimi

**Ölçümler**
- Gece boşta tüketim 26–27 Kasım'da yaklaşık %2,5/saat (önceden %1,1).
- 30 Kasım hata raporunda ekran kapalı tüketim yaklaşık %0,7/saat.

**En çok tüketenler**
- **Instagram:** 88,9 mAh, bunun 26,6 mAh'ı arka planda. `warm_heartbeat` alarmıyla kendini canlı tutuyor.
- **LinkedIn:** 10,4 mAh arka planda.
- **Mobil radyo:** Ekran kapalı tüketimin büyük kısmı (83 mAh'ın 55'i).
- **IMS servisi (VoLTE / Wi-Fi arama):**
  - 226 uyandırma alarmı ve 98 uyandırma kilidi.
  - Wi-Fi arama servisi sürekli yeniden başlıyor.

**Pil sağlığı**
- 746 şarj döngüsü, sağlık "İyi" (yaklaşık %97).
- %29'da yük altında voltaj 3530 mV'a düşmesi yaşlanmış pil ile uyumlu.

**Öneriler**
- Instagram ve LinkedIn'i Pil → **Kısıtlı** yapın.
- Wi-Fi aramayı kapatın.

---

## 3. Hata raporu (30 Kasım) bulguları

**Sorunlu**
- **Depolama:** Yalnızca %7 boş (110 GB'ın yaklaşık 8 GB'ı). En önemli sorun bu.
- **RAM baskısı:**
  - 8 GB RAM var. Raporun alındığı anda yaklaşık 2,5 GB boştu ve 2,6 GB takas alanı kullanılıyordu.
  - Brawl Stars tek başına 1,5–1,7 GB kullanıyor.
  - Oyun sırasında sistem onlarca uygulamayı kapatıyor. 29 Kasım 14:00–16:00 arasında 139 kapatma var.
- **Saatin bağlantı kopması:**
  - Galaxy Wearable'ın bağlantı servisleri (`watchmanagerstub`, `watchuniteplugin`) bellek yüzünden kapatılıyor.
  - "Düşük bellek nedeniyle bağlantı kesildi" uyarısı bundan geliyor.
- **Oyunda ani ısınma:**
  - O ana ait sıcaklık kaydı rapora girmemiş.
  - Muhtemel neden: dolu RAM, yavaşlayan depolama ve oyun yükü bir arada. Kayıtla kanıtlanamadı.
- **Gaming Hub'ın yavaş açılması:**
  - 9 açılışın 9'u zaman aşımıyla bitmiş (`T_TIMEOUT`). Pencere 0,2 saniyede geliyor ama içerik sunucudan yükleniyor.
  - Süreç sürekli bellek yüzünden kapatıldığı için her açılışta sıfırdan başlıyor.
  - "Anında Oyna"yı kapatan bir anahtar yok.

**Normal olanlar**
- Isınma yüzünden yavaşlatma yok.
- Çekirdek kaydı temiz.
- Sistem çökmesi yok.
- 03:34'teki yeniden başlatma Samsung'un otomatik yeniden başlatma özelliğinden geliyor.

---

## 4. Galaxy Buds4: kafa hareketiyle ses kesilmesi

**Bulgular**
- Aynı telefonda Buds3'te sorun yoktu, bu yüzden neden kulaklık tarafında.
- 1 Aralık 08:24 ve 08:38 kesintilerinde **bağlantı kopmamış**:
  - Pil bildirimleri kesintisiz sürmüş.
  - Kopma ya da yeniden bağlanma yok.
  - Yani kopan bağlantı değil, ses akışı. Paket kaybı oluyor.
- 08:09'da kulaklık **LE Audio** ile bağlanmış (aktif profil `LE_AUDIO`).
  - Geliştirici seçeneklerindeki SSC codec ayarı yalnızca klasik A2DP'de geçerli. LE Audio sırasında kullanılmıyor.

**Telefonda gerçekten bulunan LE Audio ayarları** (hata raporundaki Ayarlar arama dizininden alındı):
- `Bluetooth LE Audio mode`: **Disabled** seçilirse LE Audio telefon genelinde kapanır.
- `Show LE audio toggle in Device Details`: açılırsa Bluetooth → Buds4 ⚙️ sayfasında LE Audio anahtarı görünür.
- Bulmak için Ayarlar'da **"LE Audio"** aratın. Bu ayarlar geliştirici seçeneklerinin Bluetooth alt sayfasında duruyor.

**Test**
1. LE Audio'yu kapatın.
2. Bir gün aynı koşullarda müzik dinleyin.
3. Sonuç:
   - Kesinti biterse neden LE Audio'dur.
   - Sürerse kulaklıkta donanım sorunu var demektir. Bu durumda garanti değişimine gidin.

**AZD2 güncellemesi:** Telefona gelmedi. Resmî olmayan yazılım yüklenmemesi konusunda anlaştık.

---

## 5. Yapılacaklar listesi

- [ ] Depolamada en az 15–20 GB yer açın:
  - Spotify indirmeleri (11,8 GB)
  - Uygulama önbellekleri (4,5 GB)
  - WhatsApp videoları
  - Galeri çöp kutusu
  - Minecraft
- [ ] RAM Plus 2 GB'ta açık kalsın. Depolama boşaldıktan sonra sorun sürerse bir hafta kapalı deneyin.
- [ ] Galaxy Wearable ve saat eklentisini Pil → **Kısıtlanmamış** ve "Hiç uyumayan uygulamalar" listesine ekleyin.
- [ ] Instagram ve LinkedIn'i **Kısıtlı** yapın. Wi-Fi aramayı kapatın.
- [ ] Oyun sırasında şarj etmeyin. Oyundan önce arka plandaki uygulamaları kapatın.
- [ ] Gaming Hub'ın önbelleğini temizleyin ve uygulamayı güncelleyin. Oyunları doğrudan simgelerinden açın.
- [ ] Buds4'te LE Audio'yu kapatıp test edin. Sonraki bt_log ile doğrulanacak: `A2DP … CONNECTED` ve `SSC HIFI` görünmeli.
- [ ] AnyDesk'i kullanmıyorsanız kapatın ya da kaldırın. Uzaktan kontrol eklentisi arka planda çalışıyordu.
- [ ] `INTERACT_ACROSS_USERS` izninin verildiğini sonraki pil logunda doğrulayın.

---

## 6. Uzaktan erişim notu

- Bu bulut oturumu AnyDesk'e bağlanamaz ve ekranı göremez.
- Bilgisayar kontrolü için iki yol var:
  - Claude masaüstü uygulamasında Bilgisayar kullanımı açılır.
  - Ya da oturum `claude --teleport` ile bilgisayara alınır, veya Remote Control ile bir klasör paylaşılır.
- Bunlardan biri kurulursa adb komutlarını doğrudan bilgisayardan çalıştırabilirim.
