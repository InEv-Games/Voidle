# Voidle kod değişiklik günlüğü

## 19 Kasım 2026

Çalışma `UXFix` dalında başladı ve `OsmanFix` çalışma ağacında devam etti. Karşılaştırma tabanı `aefcf1a12f219165f1e45c2c24d7c8bc7951d168`. Aşağıdaki kod değişiklikleri çalışma ağacında ve henüz commitlenmedi. `addons/VAM` içindeki beş `.svg.import` farkı bu çalışma öncesinden vardı.

### Çevrimdışı süre ve kayıt slotları

Başka bir slot açıldığında `open_slot()` önceki oturumu sıfırlıyordu. Sıfırlama `_offline_measured` değerini `true` yaptığı için hedef slotun yokluk süresi atlanıyordu. Ana menüde beklerken ya da başka slota geçerken yapılan kayıt da henüz işlenmemiş yokluk süresinin başlangıç zamanını ezebiliyordu.

- `load_save()` artık her geçerli yüklemede o slotun `saved_at` değerinden `offline_seconds` hesaplıyor. `_offline_measured` kaldırıldı. Yeni dünya veya slot sıfırlaması bekleyen süreyi temizliyor.
- `save()`, `offline_pending` açıkken diske yazmayı bekletiyor. Böylece otomatik kayıt, slot değişimi veya sefer içindeki kayıt çağrıları çevrimdışı adımlar bitmeden zaman damgasını ileri almıyor.
- `HUDManager._maybe_show_offline()` simülasyonu oynanış sahnesinde çağırıyor. `run_offline()` bekleyen süreyi tamamladığında bayrağı kapatıp bir kayıt alıyor. Çevrimdışı ilerleme kapalıysa veya simüle edilecek süre bir saniyeden azsa bayrağı temizleyip simülasyona girmeden dönüyor. Özet için gerçek yokluk süresi HUD’a açık kalıyor.
- `saved_at` alanı ve kayıt sürümü `1` kullanılıyor. Varsayılan denge ayarları, en az 60 saniye yoklukta ve en fazla 24 gerçek saat üzerinden normal hızın %10’unu uyguluyor.

Dosyalar [GameState.gd](../scripts/game/GameState.gd) ve [HUDManager.gd](../scripts/system/HUDManager.gd). İlgili çağrılar `open_slot`, `load_save`, `save`, `delete_save`, `run_offline` ve `_maybe_show_offline`.

### Ay aracının çevrimdışı uçuşu

`ProductionManager` uçuşta bir Ay aracı bulduğunda geminin `travel_progress` değerini okuyordu. Bu değeri ilerleten `ShipManager` çevrimdışı döngüye bağlı olmadığı için uçuş, yokluk süresinden pay alamıyordu.

- `ShipManager._advance_travel()` canlı ve çevrimdışı uçuşun ortak ilerleme hesabı. `advance_lander_travel()` hedefe uçan `lander` gemisini ilerletir. `GameState.run_offline()` bu çağrıyı her çevrimdışı adımda üretimden önce yapar. Kayıtta seferin hedef alanı yoksa ana gezegenin Ay’ı kullanılır.
- Süre dolunca mevcut `_on_arrived()` ve `ship_arrived` yolu çalışır. `GameState._on_ship_arrived()` üzerinden Ay yörüngesi kurulur ve oyuncu iniş yerini seçebilir. Çevrimdışı çağrı yalnızca hedefe uçan Ay aracını adımlar. Serbest gemi ve yük gemisi trafiği canlı döngüde kalır.
- `offline_pending` boyunca gezegen görünümü Ay aracının kalkış animasyonunu, kameraya bağlı ayrılış takibini ve varışta otomatik kamera geçişini atlar. `tick_expeditions()` bu sırada `watched_ms` zaman damgasını hesaba katmaz. Böylece çevrimdışı hazırlık ve yörünge turu, sahnedeki bir animasyonu beklemeden uçuşa geçebilir.

Dosyalar [GameState.gd](../scripts/game/GameState.gd), [ShipManager.gd](../scripts/game/ShipManager.gd) ve [PlanetaryView.gd](../scripts/planetary/PlanetaryView.gd).

### Explore düğmesi

`GameState.EXPLORE_BUTTON_ENABLED` şu an `false`. HUD, Explore düğmesinin görünürlüğü için `explore_available()` çağırdığı için oyuncu kısayolu kapalı. Geliştiriciler hâlâ `showcase on` ve `showcase off` komutlarını kullanabiliyor. Konsolu da kapatan ara değişiklik geri alındı. `DevConsole.gd` için net Git farkı boş.

Dosyalar [GameState.gd](../scripts/game/GameState.gd), [HUD bağlantısı](../scripts/system/HUDManager.gd) ve [konsol komutu](../scripts/system/DevConsole.gd).

### Doğrulama durumu

Kod ve Git farkı okundu. Godot çalıştırılmadı ve oyun içi test yapılmadı. Bu ilk değişiklik grubu 19 Kasım playtest tasarımından önce tamamlandı.

### New Game medeniyet metinleri ve önizlemeleri

New Game’deki açıklamalar, kullanıcının onayladığı Tip 0–6 sırasıyla eşleştirildi. Sıra Gezegen Öncesi, Gezegensel, Yıldızsal, Galaktik, Evrensel, Çoklu Evren, Boyutlararası ve Yaratıcı Uygarlık. İlk taslaktaki komşu galaksi ve galaksi kümeleri eşleştirmeleri düzeltildi.

- `SessionPrep.CIVS` seçili uygarlığın İngilizce adını tutuyor. `NewGamePanel._on_civ()` çizimi o uygarlığın fetih hedefine yönlendiriyor. Tip 0 ana gezegeni ve Ay’ı, Tip 1 yıldız sistemini, Tip 2 galaksiyi, Tip 3 evreni, Tip 4 çoklu evreni, Tip 5 dört boyutlu hiperküpün izdüşümünü gösteriyor.
- İlk Tip 6 önizlemesi soyut bir yıldız alanıydı. Bazı yıldızlar sönünce aralarındaki karanlıkta Ω beliriyordu.
- Kod kapsamı New Game’in üç scripti. Final roketinin Tip 1’e geçişi kullanıcı tarafından doğrulandı. Bu geçişin kodu ile gelecekteki `interstellar_port_district.tres` kaynak dosyası bu değişiklik grubunun dışında.

Dosyalar [SessionPrep.gd](../scripts/ui/SessionPrep.gd), [NewGamePanel.gd](../scripts/ui/NewGamePanel.gd) ve [NewGamePreview.gd](../scripts/ui/NewGamePreview.gd). Görsel sonuç Godot’ta doğrulanmadı.

## 20 Kasım 2026

### New Game önizlemelerinde yörünge hareketi

- Tip 1 önizlemesi sekiz gezegen çiziyor. İç yörüngelerde küçük kayalık gezegenler, dış yörüngelerde daha büyük gezegenler var. Bu sayı New Game çizimine ait.
- Tip 2’de parlak çekirdekli, eğik bir spiral disk dönüyor. Tip 3’te farklı boydaki galaksiler kendi eksenlerinde dönerken iki yörüngeye dağılıyor. Tip 4’te üç evren diski ortak bir yörünge boyunca ilerliyor. Tip 5’te hiperküp dört boyutlu bir düzlemde dönerken çevresindeki üç eğik halka da hareket ediyor.
- Tip 6’da yıldız alanı yerini ekranın büyük bölümünü kaplayan parlak bir Ω’ya bıraktı. İşaretin dikey eksenindeki salınım, önden okunan silueti koruyor.

Kod farkı [NewGamePreview.gd](../scripts/ui/NewGamePreview.gd) içinde. Godot çalıştırılmadı ve görsel sonuç oyunda doğrulanmadı.

### Steam Wishlist ve çıkış paneli

- [MainMenu.gd](../scripts/system/MainMenu.gd) içindeki `_build_menu`, `WISHLIST ON STEAM` düğmesini ana menüde `QUIT` üstüne ekliyor. [HUDManager.gd](../scripts/system/HUDManager.gd) içindeki `show_pause_menu`, aynı düğmeyi `RESUME` altına ekliyor. İkisi de `RESUME` ile aynı `IconButton.Variant.POSITIVE` stilini ve `DemoConfig.steam_url` mağaza adresini kullanıyor.
- Ana menüde `QUIT` ve duraklatma menüsünde `QUIT TO DESKTOP`, `HUDManager.show_quit_confirmation` üzerinden mevcut `ModalPopup` bileşenini açıyor. `BACK` ile duraklatma menüsüne dönerken oyun duraklatılmış kalıyor. Çıkış onaylanırsa duraklatma menüsünden gelen akış önce kaydediyor.
- Çıkış panelinde Wishlist çağrısı ve düğmesi, ardından playtest daveti ve katılımcılara özel oyun içi hediye metni geliyor. E-posta alanı ile `SEND` düğmesi `BACK` ve `QUIT` satırının üstünde.
- E-posta entegrasyonu kodcuya devredilecek. Paneldeki `PlaytestEmail` alanı ve `PlaytestSend` düğmesi pasif. Entegrasyon sırasında bu iki bileşeni etkinleştirip düğmeye gönderim davranışı bağlanacak.

Başlangıç commit’i `aefcf1a12f219165f1e45c2c24d7c8bc7951d168`. Godot ve testler çalıştırılmadı.

### New Game açıklama alanları

- [NewGamePanel.gd](../scripts/ui/NewGamePanel.gd) içindeki `_hold_lines` açıklamaları iki satır yüksekliğine sabitliyordu. [NewGamePanel.tscn](../scenes/ui/NewGamePanel.tscn) içindeki Civilization, Start World ve Head Start metin alanları artık 72 piksel yüksekliğinde ve uzun metin için dikey kaydırma kullanıyor. `_hold_height` üç adımın panel yüksekliğini eşit tutuyor.
- `_add_row`, Dünya veya Ay düğmesine basılınca o açıklamayı panelde tutuyor. Başka bir seçeneğin üstüne gelince önizleme metni gösteriliyor, fare ayrılınca son tıklanan açıklama geri geliyor. `_show_description`, metin değiştiğinde kaydırmayı başa alıyor.
- Önceki oyunlarda açılan ve bu sürümde henüz seçilemeyen dünyaların durum satırı, dünya açıklamasıyla birlikte gösteriliyor. Narrative metinleri `SessionPrep` içinden okunmaya devam ediyor.

Başlangıç commit’i `aefcf1a12f219165f1e45c2c24d7c8bc7951d168`. Godot ve testler çalıştırılmadı.

### District uzaklık kademeleri

- [Location.gd](../scripts/game/Location.gd) yerleşim merkezleri arasındaki açıyı ölçüp en yakın yüzey district’ini seçiyor. Capital District yüzey referansları arasında. Minimum açı gezegenin yerleştirme aralığından, maksimum açı bağlı olunan City’nin yerleştirme erişimi ve referans district’in yarıçapı toplamından geliyor. `band`, aralığı üç eşit parçaya bölüyor. Standart gezegende başlangıç örneği `4°–13,5°`, kademe geçişleri yaklaşık `7,17°` ve `10,33°`.
- [TerrainSampler.gd](../scripts/planetary/TerrainSampler.gd) içindeki `territory_radius_deg` yerleştirme kontrolleri ve uzaklık kademeleri için ortak yerleşim yarıçapını sağlıyor. Coğrafya, aynı tür komşu bonusu ve araştırma çarpanları kendi kurallarını kullanıyor.
- [PlanetaryView.gd](../scripts/planetary/PlanetaryView.gd) içindeki `_location_rows`, en yakın district’in adını, km cinsinden mesafesini ve kademesini `1x` durumunda da gösteriyor. `_neighbour_effect_rows`, mevcut district’lerin kademe değişimini `Far 2x → Near 1x` biçiminde, komşuluk bonusundaki değişimi ayrı bir satırda gösteriyor.
- [ProductionManager.gd](../scripts/game/ProductionManager.gd) district, bina ve ilgili seviye geçişleri tamamlandığında konum önbelleğini yeniliyor. Çevrimdışı üretim adımları aynı kare içinde işlenirken biten inşaatlar bu yolla hesaba giriyor. [DevConsole.gd](../scripts/system/DevConsole.gd) içindeki `loc` komutu referans district’i ve hesapta kullanılan merkezden merkeze aralığı gösteriyor.

Başlangıç commit’i `aefcf1a12f219165f1e45c2c24d7c8bc7951d168`. Godot ve testler çalıştırılmadı.

### District ve Capital yakınlık bonusları

- [Location.gd](../scripts/game/Location.gd) tamamlanmış her uygun komşunun mesafesini aynı açısal `Near` kademesiyle değerlendiriyor. [BalanceConfig.gd](../scripts/game/balance/BalanceConfig.gd) varsayılanıyla her aynı tür komşu `+0,5x`, her yakın Capital District district’in türünden bağımsız `+0,5x` ekliyor. Katkılar kendi aralarında ve uzaklık çarpanıyla toplanıyor.
- Cluster Planning aynı tür bonusunu ölçekliyor. Mixed Networks ile bağlı türler bu katkının yarısını veriyor. [SkillTree.gd](../scripts/game/SkillTree.gd) açıklaması güncel tutarı hesaplamak için yarım katkı kuralını tarif ediyor. Capital katkısı `centre` alanında tutuluyor.
- [PlanetaryView.gd](../scripts/planetary/PlanetaryView.gd) içindeki `_location_rows` ve `_neighbour_effect_rows` district ile Capital yakınlığını ayrı satırlarda gösteriyor. Yerleştirme önizlemesi yeni district’in mevcut district’lere inşaat tamamlandığında vereceği yakınlık katkısını da hesaplıyor.

Başlangıç commit’i `aefcf1a12f219165f1e45c2c24d7c8bc7951d168`. Godot ve testler çalıştırılmadı.

### Rehberde district yer önerisi

- [PlanetaryView.gd](../scripts/planetary/PlanetaryView.gd) içindeki `_suggest_guide_site`, seçili district için City grubunun yerleştirme halkaları içinde örnek noktalar çıkarıyor. Her noktayı arazinin ve yerleştirme erişiminin kullandığı kontrollerle eliyor. Örnekleme minimum ve maksimum açı arasındaki üç uzaklık kademesini de kapsıyor.
- `_guide_site_score`, adayın yerleştirme kartındaki `Total` formülüne mevcut her yüzey district’inin `Location` çarpanındaki net değişimi eşit ağırlıkla ekliyor. Başlangıç çarpanlarını arama başında bir kez okuyor. Aday eklenince oluşacak çarpanları, komşuluk önizlemesinde de kullanılan `Location.breakdown_with` üzerinden alıyor.
- Rehber, o an seçili district için en yüksek puanlı geçerli adayı `SUGGESTED` işaretiyle gösteriyor. Puan hesap içinde kalıyor. Bir sonraki district’in yeri, o district yerleştirilirken yeniden seçiliyor.

Başlangıç commit’i `aefcf1a12f219165f1e45c2c24d7c8bc7951d168`. Godot ve testler çalıştırılmadı.

### Haber şeridi ve gezegende sağ tık

- [NewsFeed.gd](../scripts/system/NewsFeed.gd) içindeki `_update_hover`, farenin hangi kontrolün üzerinde olduğunu arayüzden alıyor. Üzerine gelinen ve tıklanan haber, `_label_at` ile şeridin görünür metin alanından seçiliyor. Tıklama olayın anlık konumunu kullandığı için önceki karede vurgulanan habere bağlı kalmıyor.
- [LeftPanel.tscn](../scenes/ui/components/LeftPanel.tscn) içindeki dekoratif yerleşim kapsayıcısı ve saydam boşluklar fare girdisini almıyor. Panelin düğmeleri kendi girdilerini almaya devam ediyor.
- [PlanetaryView.gd](../scripts/planetary/PlanetaryView.gd) sağ tuşa basmayı `_gui_input` üzerinden alıyor. Panelin aldığı sağ tık gezegen hareketi başlatmıyor. Gezegen üzerinde başlayan sürükleme bırakıldığında temizleniyor. Tıklama menüsünün açılması için tuşun gezegen alanında bırakılması gerekiyor.

Başlangıç commit’i `5eed8c0680bfee5184da6f07ec9c92a3088c6b46`. Godot ve testler çalıştırılmadı.

### Kazı tooltip’i

- [POILayer.gd](../scripts/planetary/POILayer.gd) kazı adını ve durumunu ortak `TooltipManager` kartında gösteriyor. Kazı sürerken kalan süre canlı güncelleniyor. Başlanmamış ve tamamlanan kazılarda kart, işareti açınca oyuncunun ne göreceğini belirtiyor. Haritadaki kazı işareti, ilerleme çubuğu ve kısa süre göstergesi korunuyor.
- [PlanetaryView.gd](../scripts/planetary/PlanetaryView.gd) tooltip’i haritanın etkileşime açık alanıyla sınırlıyor ve işaretin üzerine gelindiğinde coğrafya tooltip’ini geri çekiyor. Dünya merkez imleci de aynı kartı açıyor.
- [TooltipManager.gd](../scripts/system/TooltipManager.gd) içindeki `hide_live_tip`, kazı tooltip’inin canlı güncellemesini kendi çağrısı üzerinden kapatıyor. Kazı penceresi açılırken veya görünüm kapanırken kilitli kazı tooltip’i de kapatılabiliyor.

Başlangıç commit’i `185a44ea1d3c890ad0af6f9845ef535ea5fcae2b`. Godot ve testler çalıştırılmadı.

### First Residents bildirimi ve medeniyet etiketleri

- [Inbox.gd](../scripts/system/Inbox.gd) içindeki `_add_task`, `first_residents` görevinden Notifications satırı üretmiyor. Görev ilerleme akışı `TutorialManager` içinde duruyor.
- [ResourceBar.gd](../scripts/ui/components/ResourceBar.gd) üst bardaki rozette ulaşılan `GameState.civilization_type` değerini tam sayı olarak gösteriyor. Rozetin tooltip’i mevcut küsüratlı değeri göstermeye devam ediyor.
- [MainMenu.gd](../scripts/system/MainMenu.gd) içindeki `_slot_text`, silme onayında `Civilization Type 0` biçimini gösteriyor.

Başlangıç commit’i `81f004ebd39244643ed4006ac478f46e1dc35acc`. Godot ve testler çalıştırılmadı.

### Eski tasarım kodunun temizliği

- [Inbox.gd](../scripts/system/Inbox.gd) içindeki `_add_task`, artık eski `TutorialManager.QUESTS` listesinden satır üretmiyor. `Final rocket` hedefi kendi koşulları ve mevcut yönlendirmeleriyle geliyor.
- [MainMenu.gd](../scripts/system/MainMenu.gd) içindeki eski `IntroCard` açma ve gezinme yolları, sahne, script ve UID dosyasıyla birlikte kaldırıldı. [SessionPrep.gd](../scripts/ui/SessionPrep.gd) içinden çağrısız `_world_text`, [PlanetaryView.gd](../scripts/planetary/PlanetaryView.gd) içinden sürekli boş dönen district `Minerals` satırı çıkarıldı.
- [PlanetProgress.gd](../scripts/game/PlanetProgress.gd), [BuildingDef.gd](../scripts/game/BuildingDef.gd) ve [SkillTree.gd](../scripts/game/SkillTree.gd) içindeki çağrısız bina yükseltme ve maliyet fonksiyonları kaldırıldı. Eski bina kayıtlarındaki `level` değeri yığın birleştirmede hâlâ okunuyor. [GameState.gd](../scripts/game/GameState.gd) içinden eski `complete_act1()` ve sinyali çıkarıldı. `act1_complete` eski kayıttan okunup kayıt yeniden yazılırken korunuyor.
- [BalanceConfig.gd](../scripts/game/balance/BalanceConfig.gd) içinden kullanılmayan 600/900 km eşikleri ve önceki beş kademe alanları çıkarıldı. Repodaki `.tres` profilleri bu alanları tanımlamıyordu. Eski araştırma kimlikleri, emekli bina tanımları ve relic dönüşümü kayıt uyumluluğunda kullanılmaya devam ediyor.

Başlangıç commit’i `2a47432055cdbccda5f18d91c054658c49a26a4c`. Godot ve testler çalıştırılmadı.

### Science baz üretimi ve Ion Research Lab

- `BalanceConfig.gd` içinden genel Science çarpanı `science_income_mult` kaldırıldı. `ProductionManager.gd` içindeki `_skill_mods` ve `idle_income_rates` bu alanı artık okumuyor.
- Science District’in aylık baz üretimi Lv 1’de 1 Science. Mevcut district seviye hesabıyla Lv 2’de 1,5 Science. Aylık bina üretimleri Field Lab için 1, Research Lab, Mountain Observatory ve Forest Research Station için 2, Research Institute, Desert Research Station ve Ion Research Lab için 4, Particle Accelerator için 8 Science. Orbital Science paketleri aynı bina tanımlarını kullanıyor. Gezegen bonusundan önce paket çıktıları 3, 6, 12 ve 24 Science.
- `ion_research_lab.tres` için ilk inşa bedeli 450 Credits, aylık işletme girdisi 3 Goods. Capital District, Orbit City, Free Research ve önceki veya sonraki medeniyetlere ait laboratuvar değerleri, genel çarpan kalkınca mevcut üretimleri korunacak şekilde doğrudan tanımlandı.
- Ekonomi revizyonu tamamlandığında bütün kaynakların alım ve satım oranları birlikte gözden geçirilecek.

Başlangıç commit’i `71bb565b1adc774576cbb113457ea57da4a8f1dc`. Godot ve testler çalıştırılmadı.

### Commercial baz üretimi ve Orbital Commercial paketleri

- `commercial_district.tres` aylık baz üretimi Lv 1 için 2 Credits. Mevcut seviye hesabıyla Lv 2 toplam 3 Credits.
- Aylık baza göre Market 2, Local Trade Center, Lakeside Market ve Glacier Exchange 4, Trade Hub ve Volcanic Market 8, Commodity Exchange ve Low-Gravity Exchange 16 Credits üretiyor.
- `orbit_prefabs.csv` içindeki Orbital Commercial paketleri yüzeyle aynı bina kimliklerini kullanıyor. Otomatik kurulan üçlü paketlerin aylık baz üretimi gezegen bonusundan önce sırasıyla 6, 12, 24 ve 48 Credits.

Başlangıç commit’i `71bb565b1adc774576cbb113457ea57da4a8f1dc`. Godot ve testler çalıştırılmadı.

### Bina işletme giderleri ve coğrafya indirimi

- Demo kataloğundaki T0–T3 binalarının işletme giderleri `resources/buildings` tanımlarında maliyet tier’ine göre düzenlendi. T0 için 1 enerji, T1 için 2 enerji ve 1 Goods, T2 için 6 enerji, 3 Goods ve 1 Fuel, T3 için 18 enerji, 9 Goods, 3 Fuel ve 1 Rare Elements. Araziye veya Ay’a özel binalar mevcut `cost_tier` alanıyla bir alt kademenin giderini kullanıyor.
- Bir modelin ürettiği kaynak kendi tier giderinden çıkarıldı. Örneğin santraller enerji, Goods Factory Goods, Fuel Refinery Fuel ve Rare Metal Refinery Rare Elements tüketmiyor. Ferrite gibi mevcut tarif girdileri korundu.
- Orbital paketleri doğrudan aynı bina tanımlarını kullanıyor. Spaceport’un gideri, `ProductionManager.gd` içindeki mevcut aktif hazırlık ve soğuma çevrimlerinde tahsil ediliyor.

Başlangıç commit’i `71bb565b1adc774576cbb113457ea57da4a8f1dc`. Godot ve testler çalıştırılmadı.

## 21 Kasım 2026

### Helium-3 Reactor ve Low-Gravity Exchange giderleri

- `helium3_reactor.tres` ve `low_gravity_exchange.tres` kendi T3 kademelerini kullanıyor. İki model de T3 inşa malzemelerine ve aylık 9 Goods, 3 Fuel, 1 Rare Elements giderine geçti. Low-Gravity Exchange ayrıca 18 enerji tüketiyor. Helium-3 Reactor enerji ürettiği için enerji gideri 0 ve aylık baz üretimi 8 enerji.
- Coğrafya indirimi için binanın özel bir arazi yerleşim koşulu olmalı. `BuildingDef.gd` içindeki `cost_tier` açıklaması alanın güncel işlevini yansıtacak şekilde düzeltildi.

Başlangıç commit’i `71bb565b1adc774576cbb113457ea57da4a8f1dc`. Godot ve testler çalıştırılmadı.

### Residential kapasitesi ve Orbital Residential paketleri

- `residential_district.tres` Lv 1 baz kapasitesi 1.000 nüfus. Mevcut district seviye hesabıyla Lv 2 toplam 1.500.
- Low-rise Housing 1.000, Habitat Block, Mountain Terraces ve Forest Homes 2.000, Apartment Towers, Coastal Apartments ve Desert Habitat 4.000, Luxury Spires ve Crater Habitat 8.000 baz kapasite sağlıyor.
- `orbit_prefabs.csv` içindeki Orbital Residential paketleri aynı konut tanımlarını kullanıyor. Üçlü paketlerin gezegen bonusu öncesi kapasiteleri 3.000, 6.000, 12.000 ve 24.000 nüfus.

Başlangıç commit’i `71bb565b1adc774576cbb113457ea57da4a8f1dc`. Godot ve testler çalıştırılmadı.

### Coğrafya şartı olan binaların aylık giderleri

- Energy, Science, Commercial, Residential ve Production gruplarında özel arazi şartı olan 19 aktif bina kendi bina tier’inin aylık enerji ve kaynak giderlerini kullanıyor. `cost_tier` ile seçilen alt tier inşa malzemesi paketleri korundu.
- Üretilen kaynak binanın kendi girdilerine eklenmiyor. Bu yüzden Wind Turbine ve Tidal Generator yalnızca 1 Goods, Geothermal Plant 3 Goods ve 1 Fuel, Cavern Refinery ise yalnızca 18 enerji ödüyor.
- Production binalarının yeni çıktı dağılımı ve district’in baz maden üretimi bu denge çalışmasının ayrı tasarım kalemleri.

Başlangıç commit’i `71bb565b1adc774576cbb113457ea57da4a8f1dc`. Godot ve testler çalıştırılmadı.

### Production District ve üretim binaları

- `mining_district.tres` aylık baz ham maden üretimi Lv 1, Lv 2 ve Lv 3 için sırasıyla 1, 1,5 ve 2. Aynı tanım Ferrite ve Moonstone üreten yüzey district’lerinde kullanılıyor.
- Surface Quarry, Mine, River Extractor, Deep Drill ve Mantle Cracker aylık bazda sırasıyla 1, 2, 2, 4 ve 8 ham maden üretiyor. Geothermal Drill ayda 4 Goods için 6 enerji, 8 Ferrite ve 1 Fuel, Volcanic Mine ayda 2 Fuel için 6 enerji, 12 Ferrite ve 3 Goods kullanıyor.
- Deep-Core Refinery, Rare Refining ile açılıyor ve dağ koşulu istiyor. Ay kısıtı kaldırıldı. Aylık 18 enerji, 36 Ferrite, 9 Goods ve 3 Fuel ile 2 Rare Elements üretiyor. Mevcut kayıtlardaki binaların geçerliliği için `lunar_deep_bore` kimliği korundu.
- Cavern Refinery tek çevrimde 18 enerji gideriyle 8 Goods, 4 Fuel ve 2 Rare Elements üretiyor. Orbital Production paketleri aynı bina tanımlarını kullanıyor.

Başlangıç commit’i `71bb565b1adc774576cbb113457ea57da4a8f1dc`. Godot ve testler çalıştırılmadı.

### Capital District baz üretimi ve kapasitesi

- `city_district.tres` aylık baz Credits, Science, enerji ve ham maden çıktıları Lv 1’de 1, Lv 2’de 1,5. Ham maden gezegenin madeni keşfedildikten sonra üretiliyor.
- `DistrictDef.level_mult()` Capital District’in nüfus katkısı için seviye çarpanını 1 döndürüyor. `ProductionManager._district_income_now()` ve `PlanetaryView.gd` içindeki yükseltme tooltip’i aynı hesabı kullanıyor. City’nin 15.000 ve Capital’in 600 katkısıyla baz kapasite 15.600. Lv 1 ve Lv 2 slot sayıları sırasıyla 2 ve 3.
- Capital District tasarımına dönüldüğünde oyun mekaniklerini açacak yeni binalar ele alınacak.

Başlangıç commit’i `71bb565b1adc774576cbb113457ea57da4a8f1dc`. Godot ve testler çalıştırılmadı.

### Energy District, santraller ve Orbital Energy

- `generator_district.tres` baz enerji üretimi Lv 1’de 1, Lv 2’de 1,5. Solar Array 1, Solar Matrix, Wind Turbine ve Tidal Generator 2, Geothermal Plant ve Fission Reactor 4, Antimatter Plant ve Helium-3 Reactor 8 baz enerji üretiyor.
- Helium-3 Reactor ilk kurulum fiyatı 450 Credits. `orbital_energy_district.tres` kendi enerji gideri 0. Orbital Energy paketleri yüzeydeki santral tanımlarını kullanıyor ve gezegen bonusu öncesi 3, 6, 12 veya 24 enerji sağlıyor.

Başlangıç commit’i `71bb565b1adc774576cbb113457ea57da4a8f1dc`. Godot ve testler çalıştırılmadı.

### Ekonomi revizyonunun Fork’a aktarımı

- Bu çalışma ağacındaki ekonomi revizyonu Science, Commercial, Residential, Production, Capital ve Energy bölümlerini kapsıyor. Bina işletme giderleri kendi tier’ine göre uygulanıyor. Özel arazi şartı inşa malzemesi kademesini düşürüyor. Binanın ürettiği kaynak kendi işletme giderine eklenmiyor.
- Orbital district paketleri yüzey binalarıyla ortak tanımları kullanıyor. Trade alım ve satım oranları sonraki denge turuna bırakıldı. Capital District için oyun mekaniklerini açan yeni binalar ayrıca tasarlanacak.
- Fork’a gönderilecek güncel kaynak farkını repo kökünde `git diff --no-ext-diff 71bb565b1adc774576cbb113457ea57da4a8f1dc` ile inceleyebilirsin.

## 22 Kasım 2026

### Ekonomi takibi ve tasarım sırası

- Trade fiyatları aşağıdaki revizyonda güncellendi. Sıradaki tasarım konusu, yeni mekanikler açan Capital District binaları. Trade karşılaştırmasında aynı üretim tier’indeki binaların aylık çıktıları ve tükettikleri satılabilir girdiler referans fiyatla Credits’e çevriliyor.
- Upgrade Tree çalışmasında her dal önce kendi içinde ele alınacak, dalların birleşme noktaları daha sonra belirlenecek. Spaceport’un Rare Elements ihtiyacı, Ay’da 100 Moonstone çıkarma koşulu ve final roketinin 1.200 Moonstone ile 12.000 Credits maliyeti bu turda tekrar kontrol edilecek.
- Ödeme karşılanmayan depolar için kapasiteyi koruyan, üretimi %10 düşüren ve kaynak tooltip’inde nedenini gösteren bir ceza önerildi. Uygulama ayrıntıları tasarımda açık.
- Standard başlangıç bütçesi ve tutorial atlama ödülü, oyuncunun ödülü aldığı rehber akışıyla birlikte daha sonra değerlendirilecek.
- Narrative turunda geçici piyasa olayları için ayrı bir CSV hazırlanacak. Olayın etkilediği kaynak, fiyat değişimi, süre ve haber ile Trade tooltip’inde gösterilecek neden birlikte tanımlanacak.

### T1–T3 bina üretimi ve demo Trade fiyatları

- T1 binalarda seçilen baz çıktılar 4 Science, 4 enerji, 12 Credits, 4 ham maden ve 6.000 nüfus kapasitesi. T2’de 20 Science, 28 enerji, 64 Credits, 20 ham maden ve 32.000 nüfus kapasitesi. Geothermal Drill ayda 8 Goods üretiyor.
- T3 binalarda seçilen baz çıktılar 120 Science, 120 enerji, 320 Credits, 120 ham maden, 3 Rare Elements ve 120.000 nüfus kapasitesi. Ion Research Lab 2.250 çalışan kullanıyor. Cavern Refinery aylık 180 enerji tüketiyor ve 8 Goods, 4 Fuel, 2 Rare Elements üretiyor.
- Orbital paketler aynı `.tres` bina tanımlarına bağlı olduğu için yeni çıktıları doğrudan alıyor.
- `Trade.gd` içindeki demo referans fiyatları Science 3, Ferrite 3, Moonstone 6, Goods 8, Fuel 30 ve Rare Elements 120 Credits. `run_orders()` otomatik satış emri için %10, otomatik alış emri için %5 fiyat hareketi sınırı kullanıyor. Bu sınırlar hedef stok emirlerine uygulanıyor.

Başlangıç commit’i `4e24e5f990ed9c05c18fe176936ccecf9fab90e5`. Godot ve testler çalıştırılmadı.

### New Game öğretici seçimi

- `NewGamePanel.gd` öğretici bir kez tamamlanana kadar Tutorial seçimini açık tutuyor. Sonraki yeni oyunlarda oyuncu öğreticiyi açıp kapatabiliyor. Seed, Random ve Head Start seçenekleri yalnızca öğretici kapalıyken gösteriliyor. Aynı panelde öğretici tekrar kapatıldığında serbest başlangıç için yazılan seed ve seçilen Head Start geri geliyor.
- `_on_begin()` ve `SessionPrep.tutorial_seed()` öğreticili oyunun önizlemesinde ve kaydında `847209631758492063` kodundan üretilen aynı seed’i kullanıyor. Kod mevcut `seed_of()` fonksiyonuyla arazi üreticisinin desteklediği aralığa dönüştürülüyor. Öğretici Tip 0, Terran, Rocky Moon ve Standard başlangıcını alıyor.
- `GameState._apply_new_game_start()` öğretici kapalı açılan yeni oyunun rehber adımlarını tamamlanmış durumda başlatıyor. Böylece eski isteğe bağlı kontrol listesi ve atlama ödülü yeni serbest oyunda devreye girmiyor. Mevcut kayıtlar kendi rehber durumlarını okuyor.
- O tarihte sıradaki tasarım işi Head Start seçeneklerini gözden geçirmekti. Bu karar 24 Kasım’da ırk seçimiyle değişti. Narrative turunda danışmanın «Tamam» konuşmalarındaki kaynak desteğinin her adım için nedeni yazılacak.

### Koloni öğreticisi ve Capital District binaları

- `ColonyTutorial.gd`, kamera kontrolünden ücretli Bolo atamasına kadar 46 adımı çalıştırıyor. Kayıt `story_flags` içinde adımı, oyuncunun onayını, gereken eylemleri ve önerilen koordinatları saklıyor. Mother Superior ve High Father ilk adımlarda dönüşümlü konuşuyor. Seçim tamamlanınca konuşmacı mevcut danışman oluyor. Her adımda Continue var. Onay anında yalnızca adımın inşa, araştırma, işlem veya ilk üretim çevrimi için eksik kaynaklar ekleniyor.
- `TutorialSites.gd`, `PlanetaryView.gd` ve `Location.gd` City ile beş district’i baştan planlıyor. District’lerde mesafe, komşuluk ve coğrafyanın toplamı 2× olan noktalar tercih ediliyor. Energy için gerçek Mountain veya Tundra koşulu aranıyor. Tek harita işareti çıkıyor ve tıklama işaretin koordinatına oturuyor. Arama tam eşleşme bulamazsa geçerli seçenekler içinden 2× hedefine en yakın planı kullanıyor. Öğretici boyunca mesafe kademesinin referans erişimi sabit. Residential ve Energy için Capital’e doğrudan bağlantı yol ağına ekleniyor.
- Capital’e Survey Office, Communications Station, Government Building ve Archaeology Bureau eklendi. Baz inşa fiyatları sırasıyla 180, 200, 240 ve 300 Credits. Archaeology Bureau ayrıca baz 10 Goods istiyor. Mevcut district içi fiyat artışı inşa sırasında uygulanıyor. `BuildingDef.gd`, `PlanetaryView.gd`, `HUDManager.gd`, `NewsFeed.gd` ve `Inbox.gd` lensleri, haberi, atamayı ve kazıyı ilgili tesis ve öğretici adımına bağlıyor. Her district’in lensi kendi adımında açılıyor ve oyuncu yerleştirmeden önce lensi seçiyor. Tesisler yeni serbest oyunda da kullanılabiliyor. Eski kayıtlar önceki açılış kurallarını okuyor.
- `Economy.gd` ve `ProductionManager.gd`, öğreticili koloninin ilk City’sinde 200 ek konutla başlıyor ve City Lv 2’de bunu 10.000’e çıkarıyor. Capital District’in kendi konut üretimi ayrı kalıyor ve Cradle World’ün %10 nüfus bonusu hesaba katılıyor. Warehouse kurulana kadar ham madde kapasitesi 20. İlk Ferrite teslimatında taşan 2 birim haber şeridinde belirtiliyor. Notifications, gerçek nüfus ve enerji açıkları ile boş yuvaları ilgili panele bağlıyor. Öğretici, Lv 2 Residential genişletmesini ve bir Low-rise Housing yerine Habitat Block kurmayı içeriyor.
- `SkillTree.gd` ve `SkillTreeView.gd`, ilk araştırmada Mining Operations’ı hedef gösteriyor ve satın alımdan sonra yeni düğümleri ile fiyatları oyuncu ağacı kapatana kadar ekranda tutuyor. Civilization Studies uzay dalının ilk adımı. Satın alınan her araştırma seviyesi diğer araştırmaların fiyatını profil oranıyla artırıyor. Ücretsiz Head Start araştırmaları ve miras alınan seviyeler bu sayaca eklenmiyor. `ResourceBar.gd` takvimi ve Type göstergesini Civilization Studies sonrasında açıyor.
- `Trade.gd` ve `TradePanel.gd`, öğreticide gerçek 50 Ferrite satışı ve Goods alımı istiyor. Trade Automation öğretici dışında. `Excavations.gd` ilk The Toppled Stones kazısını öğreticide bir koloni ayına indiriyor. Sonuçta mevcut Bolo sahnesi çalışıyor. Öğreticiyi bitirmek için oyuncunun Government üzerinden ücretli Bolo atamasını onaylaması gerekiyor.
- Notifications’ın kalıcı görev ve koloni takip işlevi ve danışman desteğinin hikâye gerekçeleri ayrı ele alınacak. Geçici Trade olayları için anlatı turunda ayrı CSV hazırlanacak.

Başlangıç commit’i `6eac4eb`. Godot ve testler çalıştırılmadı. Sabit seed’de bütün district’lerin tam 2× alması ile nüfus ve enerji dengelerinin iki danışman seçimiyle seyri oyun içinde doğrulanmadı.

- Açılış düzeltmesi. `ColonyTutorial.gd` içindeki bildirim satırı üreticisi ve beş çağrısı `_notification_row()` olarak adlandırıldı. Önceki `_notification()` adı Godot’un `Object._notification(int) -> void` metoduyla çakışıyor ve `GameState` yüklenirken parse hatasına yol açıyordu.

## 24 Kasım 2026

### Güncel tasarım sırası

1. **New Game ırk seçimi.** Head Start kaldırılacak. Oyuncu portreler arasından bir ırk seçecek ve seçtiği ırk oyuna bir avantajla başlayacak. Irklar, portreler ve avantajlar tasarım turunda belirlenecek.
2. **District binaları.** Yeni yönetim binaları T2 inşa maliyeti ve aylık gider kullanacak. Pasif üretim katkıları sıfır olacak.
   - **Energy.** Önerilen ad Acil Müdahale Merkezi (*Emergency Response Center*). Zarar veren büyük olaylarda anlatı paneli sonucu kabul etme ve enerjiyle müdahale etme seçeneklerini gösterir. İkinci seçenek bina tamamlanınca kullanılabilir. Müdahale seçilirse olayın zararı önlenir ve bir koloni ayı boyunca toplam enerji tüketimi %20 artar.
   - **Residential.** Sivil İdare, oyuncunun ortada lider olarak göründüğü Government ekranını ve bir yardımcı koltuğunu açar. Mevcut danışman seçimi devam eder.
   - **Production.** Wonder İnşaat Ofisi çalışma adıyla planlanan bina, Wonder inşasını açar. Wonder, City ölçeğinde bir yapı olacak ve gezegen başına bir tane kurulabilecek. Türleri, maliyetleri ve etkileri ayrı bir tasarım turunda belirlenecek.
   - **Commercial.** Trade Automation araştırması Ticaret İdaresi’ni açar. Otomatik Trade bina kurulunca kullanılabilir.
   - **Science.** Rocketry ile açılan mevcut Spaceport, Capital’den Science District’e taşınır.
3. **Upgrade Tree.** Her yeni district binası bir araştırma ile açılacak. Dallar kendi içinde düzenlenirken bu binaların düğümleri ve önkoşulları belirlenecek. Sonra dalların birleşme noktaları tasarlanacak.
4. **Narrative ve rastgele olaylar.** Minör ve majör rastgele olaylar için danışman repliklerini içeren ayrı bir CSV hazırlanacak. Olayın ölçeği, ne zaman gerçekleşebileceği, etkisi ve danışmanın oyuncuya ne söylediği tanımlanacak. Çevrimdışı yaşanan olaylar Welcome Back akışında ele alınacak. Geçici Trade fiyat olaylarının CSV’si de ayrı iş olarak sırada. Danışman ana anlatıyı yürütecek. Yardımcı kamuya basın açıklamaları yapacak ve News haberlerinde adıyla yer alacak. Bu açıklamaların metinleri ve tetikleyicileri Narrative turunda belirlenecek.
5. **Notifications.** Narrative sonrasında kalıcı koloni takip paneli olarak tasarlanacak.

## 25 Kasım 2026

### District yönetim binaları

- `emergency_response_center`, `civil_administration`, `wonder_construction_bureau` ve `trade_administration` sırasıyla Energy, Residential, Production ve Commercial yüzey district’lerine eklendi. Her biri bir slot, 750 çalışan, 450 baz Credits ve profilin T2 inşa malzemelerini kullanıyor. Aylık giderleri 6 enerji, 3 Goods ve 1 Fuel. Çıktıları ve pasif bonusları sıfır. Her model bir district’te bir kez kurulabilir.
- `SkillTree.gd` yönetim binalarının açılma noktalarını bağlıyor. Emergency Response şimdilik Solar Matrix’ten, Civil Administration Habitat Blocks’tan, Wonder Construction Deep Drilling’den geliyor. Üçünün baz bedeli 350 Science. Mevcut Trade Automation düğümü 300 baz Science ile Trade Administration’ı açıyor. Düğüm konumları, bedelleri ve önkoşulları Upgrade Tree turunda yeniden değerlendirilecek.
- `Trade.has_automation()` otomatik emirleri ve taşma satışını çalışan bir Trade Administration’a bağlıyor. Bina devre dışı kalırsa kayıtlı emirler durur. Trade paneli durumu yeniler. Manuel Trade Access ve Force Buy için mevcut akış korunur.
- `GovernmentPanel.gd` Civil Administration tamamlanınca danışman, ortada oyuncu ve basın yardımcısını gösteriyor. Irk seçimi ve oyuncu portreleri tasarlanana kadar ortada mevcut silüet var. İlk danışman seçimi Capital’deki Government Building’den açılıyor. Eski kayıtların önceki kabinesi Civil Administration kurulana kadar kullanılabiliyor. Yeni hükümet açılınca eski bakanlık bonusları devreden çıkıyor ve yardımcı kendi pasif bonusunu uygulamıyor. Atama mevcut kayıt ve görev süresi alanlarını kullanıyor. News şeridi yardımcının atama açıklamasını ve gezegen seviyesi haberlerinde adını gösteriyor. Diğer kamu açıklamaları Narrative turunda yazılacak.
- `Narrative.offer_major_incident()` danışman portresiyle sonucu kabul etme ve acil güç kullanma seçeneklerini açıyor. Acil güç için çalışan Emergency Response Center gerekiyor. Müdahale hasarı önlüyor, bir koloni ayı boyunca enerji talebini %20 artırıyor ve bitiş zamanı kayda giriyor. Enerji tooltip’i ek talebi ayrı gösteriyor. `incident preview` geliştirici komutu akışı açıyor. Sonucu kabul etme yolunda en fazla 5 Goods kaybediliyor. Rastgele olay havuzu, tetikleyiciler ve CSV Narrative turunda eklenecek.
- `BuildingDef.gd` Wonder inşa yetkisini ilgili gezegendeki tamamlanmış Wonder Construction Bureau’ya bağlıyor. Gezegen başına bir Wonder sınırı, farklı modelleri ve inşaatı sürenleri de kapsıyor. City ölçeğindeki Wonder’ların türleri, maliyetleri ve yerleştirmesi ayrıca tasarlanacak.
- Spaceport’un yeni inşa yeri yüzeydeki Science District. Rocketry, T3 tarif ve mevcut işlevleri korunuyor. `PlanetaryView._spaceport_pad()` yeni yerini buluyor, eski kayıtta Capital’de inşa edilmiş Spaceport’u da bulmaya devam ediyor. Roket ve Ay hazırlığı mevcut Spaceport durumunu kullanıyor.

Başlangıç commit’i `6eac4eb`. Godot ve testler çalıştırılmadı.

## 26 Kasım 2026

### New Game koloni kurulumu

- New Game'in son adımında Head Start seçeneklerini Colony Setup ile değiştirdim. Lider ve koloni adları isteğe bağlı ve 20 karakterle sınırlı. Dünya adı ve seed alanları kendi işlevlerini sürdürüyor. Logo seçici demo ve web sürümlerinde kilitli. Diğer sürümlerde oyuncu mevcut UI simgelerinden birini seçebiliyor ve logo kayıtla birlikte saklanıyor. Government iki adı ve seçili logoyu gösteriyor. Kayıt listesinde koloni adı görünüyor.
- Öğreticisiz yeni oyunda beş Colony Trait'ten biri seçiliyor. Light Watch Energy üretimine, A Spare Room konut kapasitesine, The First Stall Credits gelirine, Second Reading Science üretimine ve The Last Crate Ferrite ile Moonstone çıkarımına %10 ekliyor. Bonus ilgili yüzey ve yörünge district ailelerinin çıktısına uygulanıyor. Birden fazla maden çıkaran gövdelerde bonus sadece Ferrite ve Moonstone payına gidiyor. Kaynak tooltip'leri özelliğin adını ve etkisini gösteriyor.
- Rehberli başlangıçlar sabit seed ve mevcut standart bütçeyle açılıyor. Bu kayıtlarda isim seçilebiliyor ve Colony Trait uygulanmıyor. Öğreticisiz başlangıçlar da standart bütçeyi kullanıyor. Eski Head Start araştırmaları ve varsa kullanılmamış Industry district hakkı mevcut kayıtlarda okunmaya devam ediyor. İsimler ve Colony Trait isteğe bağlı kayıt alanları olarak eklendi.

Başlangıç commit'i `1ecaf12`. Godot ve testler çalıştırılmadı.

### Coğrafya ve özel binalar

- `Kitap1.xlsx` dosyasındaki X işaretleri baz district çıktısının arazi bonusu, O işaretleri özel bina şartı olarak uygulandı. 14 coğrafyada 25 bonus ve 15 özel bina eşleşmesi var. Arazinin üzerinde ve yakınındaki mevcut bonus oranları korundu. Plain, Residential ve Commercial lenslerinde kendi rengiyle gösteriliyor.
- Glacier harita üretiminden, lenslerden ve bonuslardan çıkarıldı. Eski kayıtlardaki Glacier etiketi yüklemede temizleniyor. Kar görseli ve Tundra arazi türü devam ediyor.
- Geothermal Plant → River Hydro Plant (River), Geothermal Drill → Plains Factory (Plain), Glacier Exchange → Tundra Exchange (Tundra), Volcanic Market → Rift Market (Geothermal Rift), Mountain Observatory → Volcanic Observatory (Volcanic Field), Forest Research Station → Rift Research Station (Geothermal Rift). Araştırma adları ve yerleşim şartları güncellendi. Bina kimlikleri, tier, inşa maliyeti, iş gücü, gider ve baz çıktı değerleri korundu.
- Coastal Apartments, Crater Habitat, Deep-Core Refinery, Cavern Refinery ve Ion Research Lab yeni inşadan çıkarıldı. Eski kayıtlardaki inşa edilmiş modellerin tanımları duruyor. Yalnızca emekli modelleri açan dört araştırma kaldırıldı. Rare Refining, Rare Metal Refinery'yi açmaya devam ediyor. Coğrafya uzmanlıkları geçerli düğümlere bağlandı ve Plain uzmanlığı eklendi.
- Yeni öğretici yerleşimleri Wind Turbine için Mountain seçiyor. Önceden Tundra'ya kurulmuş bir öğretici Energy District'i, mevcut oyununda türbin adımını tamamlayabiliyor. Yeni arazi bonusları aynı seed'de yer seçimi ve baz gelir dağılımını değiştirebilir.
- Denge açısından Plains Factory'nin düzlükte daha geniş yer seçimi var. Ay'da yeni Crater Habitat, Cavern Refinery ve Ion Research Lab kurulamadığı için aynı tier'deki standart modeller ve ayrı ürün hatları daha önemli. Godot çalıştırılmadı.

## 27 Kasım 2026

### Tip 0 Upgrade Tree

- `TipZeroLayout.gd` onaylanan 87 düğümün konumlarını ve bağlantılarını tutuyor. Beş dal şimşek, fabrika, çift ok, ev ve laboratuvar şişesini çiziyor. Dıştaki 18 düğüm kapalı bir 0 oluşturuyor. Tepedeki hat Spaceport, yörünge, Ay ve Tip 1 önizlemesine çıkıyor.
- `SkillTree.gd` çizilen bağlantılardan iki yönlü araştırma komşuluğunu kuruyor. Photovoltaics ile Geothermal Rift, Old Ruins ile Tidal Power ve Rift Trade ile High-Rise Housing arasında geçiş var. Forest Specialisation, Production tarafından Energy'ye bağlanıyor. Plain Specialisation ile Market Stalls arasında doğrudan geçiş yok. Kaynak erişiminin ve uzay hattının zorunlu araştırmaları ile fiziksel koşulları korunuyor. Science taban fiyatlarında mevcut değerler kullanılıyor.
- `SkillTreeView.gd` ilk açılışta Tip 0 ağacını ekrana sığdırıyor. Satın alınan düğümler dolgu ve kenar rengiyle ayrılıyor. Öğreticide bütün düğümler görünür ve danışmanın istediği araştırma vurgulanır. Satın alma kısıtı, Wind Power öğretici adımı ve dev konsolunun görünürlük komutları korunuyor.
- Taslaktan çıkarılan on araştırma yeni alım, fiyat artışı ve buyout kapsamından çıkarıldı. Eski kayıtlar satın alınmış seviyeleri ve etkilerini okumaya devam ediyor. Storage Facility yeni oyunlarda Deep Drilling ile açılıyor. Bulk Storage almış eski kayıtlar mevcut yapı hakkını koruyor.
- District Charter, `Leveling.city_max_districts()` üzerinden her City'ye +1 district yeri veriyor. Yerleştirme ve City paneli aynı sınırı okuyor.

Başlangıç commit'i `dae9ed2`. Kaynak farkı incelendi. Godot ve oyun testleri çalıştırılmadı.

### Coğrafya uzmanlığı göstergeleri

- `FeatureMap.feature_base_bonus()` baz arazi katkısını ortak kaynaktan hesaplıyor. `FeatureMap.bonus_for()` üretim için uzmanlığı dahil ediyor, district paneli için yalnız baz katkıyı da döndürebiliyor.
- `PlanetaryView.gd` yerleştirme kartında ve harita lensinin tooltip'inde her arazinin baz bonusuyla araştırma katkısını ayrı satırlarda gösteriyor. District panelinde ilgili araştırma etkisi varsa `Specialisation` satırı çıkıyor. Mevcut toplamlar baz ve araştırma katkısını birlikte kullanıyor.

Başlangıç commit'i `dae9ed2`. Godot ve oyun testleri çalıştırılmadı.

### Ortak bina inşa tarifesi

- `BalanceConfig.gd` demonun T0–T3 binalarını ortak baz Credits, iş gücü ve malzeme tarifesine bağlıyor. T0 75 Credits ve 125 çalışan, T1 150 ve 250, T2 450 ve 750, T3 1.350 ve 2.250. Konut ve Capital binaları da kendi tier tarifesini kullanıyor.
- `BuildingDef.econ_tier()` gerçek arazi yerleşim şartı olan aktif binalarda maliyet tier'ını bir düşürüyor. İndirim Credits, iş gücü ve inşa malzemelerinin üçünü de kapsıyor. Bir modele yalnızca Ay'da izin verilmesi indirim sağlamıyor. Üretim ve aylık işletme tarifeleri kendi bina değerlerinden okunuyor.
- `Economy.building_repeat_cost()` yüzey inşası ve yörünge hazır paketleri için ortak fiyatı ve mevcut tekrar çarpanını hesaplıyor. Eski kayıtlarda ödenmiş ücretler ve iade kayıtları korunuyor. Emekli modellerin eski tanımları kayıtlarda kullanılabiliyor.
- `ColonyTutorial.gd` Archaeology Bureau için Trade'de hedef Goods stokunu gerçek inşa maliyeti ve mevcut iki Goods payıyla hesaplıyor. Yapım adımındaki kaynak desteği aynı tarife üzerinden geliyor. Eski öğretici kaydında onaylanmış bina adımı yeni tarifeye göre eksik kalırsa mevcut destek diyaloğu bir kez yeniden açılıyor.

Başlangıç commit'i `dae9ed2`. Godot ve oyun testleri çalıştırılmadı. Son öğretici turunda standart iş gücü değerlerinin eşiklere etkisi de incelenecek.

### Simetrik Tip 0 ağacı ve Ay araştırmaları

- `TipZeroLayout.gd` onaylanan 91 düğümlü yerleşimi ve 11 düğümlü dış 0 halkasını kullanıyor. Beş Ay araştırması doğrudan halka üzerinde. Dış bağlantılar dalların dış ucundan çıkıyor. `SkillTreeView._draw_tip_zero_connections()` iç bağlantıları düz çizgi parçalarıyla ve dış halkayı elips yaylarıyla çiziyor.
- `SkillTree._ready()` bina açan Tip 0 araştırmalarına binanın gerçek T0, T1, T2 veya T3 tier'ına göre 100, 300, 900 veya 2.700 baz Science veriyor. Birden çok bina açılıyorsa en yüksek tier kullanılıyor. Araziye özel inşa indirimi araştırma fiyatını etkilemiyor. Ücretsiz başlangıç hakları, bina açmayan araştırmaların baz fiyatları ve mevcut Science fiyat artışı korunuyor.
- Fuel Processing ilk Fuel açılışı. Production District'i açtıktan sonra Basic Processing veya Mining üzerinden ulaşılabiliyor. Dense Fuel, Volcanic Mining, Fuel Processes, Heat Recovery ve Rare Processing Fuel Processing istiyor. Rocketry ve Fission Power aynı Fuel erişimine bağlı. Mantle Cracking için Rare Processing gerekiyor.
- `Settlement.refund_rate()` Recycling'in iki seviyesini kullanıyor. Söküm iadesi araştırmasız %50, ilk seviyede %65 ve ikinci seviyede %75. `SkillTree.load_save_data()` eski Recycling düğümlerini birleşik araştırmanın karşılık gelen seviyelerine dönüştürüyor.
- Lunar Materials, farklı dallardaki beş Ay binası araştırmasının ortak önkoşulu. Bu binalar kendi türündeki Ay yüzey district'inde arazi şartı olmadan tam T3 inşa tarifesiyle kuruluyor. Dört model ayda 18 Moonstone ek gider ödüyor. Cavern Refinery ayda 72 enerji ve 53 Moonstone ile 8 Goods, 4 Fuel ve 2 Rare Elements üretiyor.
- Eski kayıtların Lunar Materials ile açtığı Helium-3 Reactor ve Low-Gravity Exchange hakları korunuyor. Önceki Volcanic Mining veya Dense Fuel sahibi kayıtlar Fuel erişimini miras alıyor. Yeni kayıtlarda her Ay binası ayrı araştırma istiyor. Final roketi hattı Lunar Materials ve Ay'da çıkarılan Moonstone üzerinden ilerliyor.

Başlangıç commit'i `dae9ed2`. Kaynak ve veri referansları incelendi. Godot ve oyun testleri çalıştırılmadı.

### City başına bir T4 Wonder

- Wonder'lar bir yüzey district'inde iki bina yuvası kullanıyor. `PlanetProgress.has_wonder_in_city()` aynı City'ye bağlı district'lerdeki tamamlanmış ve inşaatı süren Wonder'ları sayıyor. Her City'nin hakkı ayrı. Construction Bureau bir kez tamamlandığında gezegenin City'leri Wonder kurabiliyor. Capital listesine Wonder eklenmedi.
- `BuildingDef` ve `Economy`, Wonder'ın baz inşa Credits, malzeme ve iş gücü değerlerini aktif T3 tarifesinden üç katlıyor. Güncel profilde her Wonder 6.750 iş gücü istiyor. Baz inşa paketi 4.050 Credits, 540 Ferrite, 135 Goods, 45 Fuel ve 15 Rare Elements. Mevcut district içi fiyat artışı uygulanıyor.
- Beş Wonder'ın sabit çıktısı City desteğine çevrildi. Continental Power Station enerji üretimine, Grand Habitat konut kapasitesine, Deep Excavation Complex ham maden, Goods, Fuel ve Rare Elements üretimine, Grand Exchange Credits üretimine, Planetary Research Complex Science üretimine %10 ekliyor. `Economy._supports()` çalışabilen Wonder'ları mevcut City destek hesabına katıyor.
- Beş Wonder da ayda 54 Energy, 27 Goods, 9 Fuel ve 3 Rare Elements harcıyor. `ProductionManager` Wonder duraklatıldığında ve işletme durumu değiştiğinde destek önbelleğini yeniliyor.
- `PlanetaryView` bina listesinden Wonder seçilince konum seçimine geçiyor. Normal tıklama ve Force Buy yolu yalnızca geçerli alan onaylandıktan sonra ücret alıyor. Seçilen nokta `PlanetProgress.build_in_district()` üzerinden bina kaydına yazılıyor. `POILayer` inşaat ve tamamlanmış bina için, normal district ikonundan %20 küçük geçici anıt simgesini kullanıyor. `Settlement.move()` taşınan district ile Wonder konumunu aynı dönüşle taşıyor.
- Wonder'ın yapım ve işletme kartlarında standart bina kartının 1,5 katı asgari yükseklik kullanılıyor. Bina tooltip'i City desteğini ve ilgili giderleri gösteriyor.

Başlangıç commit'i `dae9ed2`. Kaynak referansları incelendi. Godot ve oyun testleri çalıştırılmadı.

### Zorunlu öğretici ve yerleşim yardımı

- `NewGamePanel` aynı öğretici dünyasını iki yerleşim seçeneğiyle sunuyor. `Placement Assist` varsayılan olarak açık. `GameState._apply_new_game_start()` yeni kolonilerde öğreticiyi başlatıyor ve tercihi `story_flags` içinde saklıyor. Mevcut kayıtlar aynı ilerleme noktasından yükleniyor. Tercih alanı bulunmayan öğretici kayıtları yardımlı kabul ediliyor.
- `PlanetaryView` yerleşim işaretini ve tıklamanın o noktaya oturmasını yardım seçeneğine bağlıyor. Yardım kapalıyken yer seçimi normal arazi, mesafe ve City bağlantısı kontrollerinden geçiyor. Dağlık Energy önerisi bulunamazsa geçerli diğer arazilerden öneri aranıyor.
- `ColonyTutorial` mevcut Energy District'in bina kurma şartına göre Wind Power ve Wind Turbine ya da Solar Matrix araştırması ve binasını hedefliyor. Araştırma vurgusu, danışman metni, inşa izni ve eksik kaynak desteği aynı seçimi kullanıyor. İnşa bedeli standart tarifeden hesaplanıyor ve destek ilk aylık Goods giderini de kapsıyor.
- `SkillTreeView` seçilen araştırmayı vurguluyor. `HUDManager` ayarlarda yeni oyunların öğreticiyle açıldığını gösteriyor.

Başlangıç commit'i `3b45694`. Godot ve oyun testleri çalıştırılmadı.

### Depo kapasitesi aşımında üretim cezası

- `Economy.over_capacity_resource()` ham maden ve işlenmiş kaynak stoklarını güncel depolama sınırlarıyla karşılaştırıyor. Herhangi bir stok sınırı aştığında %10 üretim cezası uygulanıyor. Kapasiteyle eşit stok normal. Birden fazla kaynak sınırı aşsa da ceza sabit ve bütün stoklar kapasiteye sığdığında kalkıyor. Depo yıkımı sonrası eldeki fazla stok mevcut kuralla korunuyor.
- `ProductionManager` cezayı bina ve district üretim miktarına, enerji üretimine ve boştaki nüfusun sağladığı Credits ile Science gelirlerine uyguluyor. Konut kapasitesi ve işletme girdileri kendi tarifelerini kullanıyor. Çevrimdışı ilerleme aynı üretim yolunu kullanıyor. Depo tamamlandığında, kapasite düştüğünde ve stok değiştiğinde ilgili önbellekler yenileniyor.
- `ResourceBar.gd` üretim tooltip'lerinde kapasiteyi aşan kaynağı ve cezanın yüzdesini gösteriyor.

Başlangıç commit'i `99d7977`. Godot ve oyun testleri çalıştırılmadı.

### Rastgele koloni olayları

- `ColonyEvents.gd` öğretici tamamlandıktan sonra her koloni ayını bir kez değerlendirir. Minör olay için 6, majör olay için 24 aylık asgari ara vardır. Ardından aylık ihtimal minörde %5–20, majörde %3–8 arasında yükselir. Kayıt slotunun takvimi, bekleyen olayları ve takip sahneleri `GameState.story_flags` içinde saklanır.
- `colony_events.csv` iki minör örnek, gezegen ölçeğinde toz fırtınası ve City ölçeğinde kıyı taşkını içerir. `colony_event_advisors.csv` olay kimliği, sahne ve danışman kimliğine göre farklı replik kullanılmasını sağlar. İçerik hedefi Narrative turunda 20 majör ve 100 minör olaydır.
- `Narrative.gd` mevcut DialoguePanel'e koşullu seçenekleri ve etkilerinin tooltip'lerini bağlar. Minör seçim ödül havuzunu değiştirir. Majör kararda malzeme harcaması, geçici enerji üretimi düşüşü veya kalıcı bina kaybı olaya göre gösterilir. Hasar seçeneği en fazla iki sıradan Market ya da Research Lab türü bina kaybettirir. `Settlement.gd` incident kaybına yıkım iadesi ödemez. Çalışan Emergency Response Center hasarı önler ve toplam enerji talebini bir ay boyunca %20 artırır.
- `ProductionManager.gd` geçici şebeke kısıtını ilgili gezegenin üretimine yansıtır ve enerji tooltip'inde ayrı satırda gösterir. Majör kararlar 24–48 koloni ayı sonra seçime göre farklı sahne ve sonuç üretir.
- Çevrimdışı simülasyon en fazla üç yeni minör olayı o sırada aktif danışmana çözdürür. Gerçek ödüller dahil net kaynak değişimi ve danışmanın olay özeti Welcome Back sahnesine kaydedilir. Bekleyen tek majör karar dönüş özetinden sonra açılır. Çevrimdışı süre, üretim ve depolama kuralları mevcut ekonomi akışından gelir.

Başlangıç commit'i `8282c3f`. Godot ve oyun testleri çalıştırılmadı.

### Olay seçimleri, tooltip ve Inbox düzeltmesi

- `TooltipManager.gd` duraklatma sırasında da açıklamaları yerleştirir. `DialoguePanel.gd` fareyle veya klavye ve gamepad ile vurgulanan seçeneğin açıklamasını düğmenin yanında açar. Kilitli seçeneklerde de koşul metni gösterilir.
- Oyun sırasında minör olaylar mevcut diyalog panelinde zamanı durdurur. Minör ve majör kararlar açıklamadan sonra ayrıca Continue istemeden seçenekleri açar. Notifications paneli açıkken olay sahnesi sırasını bekler.
- `Inbox.gd` kart yenilendiğinde veya kapandığında sırada kalan boyutlandırma ve odak işini iptal eder. Böylece `_fit_card` serbest bırakılmış bir kontrolle çağrılmaz.

## 28 Kasım 2026

### Narrative açılış taslağı

- Açılış, danışman seçimine kadarki öğretici ve Lazarus arşivi `resources/narrative/story_scenes.csv` içine İngilizce ve Türkçe yazıldı. Mevcut sahne kimlikleri ve İngilizce replikler korundu. Yeni satırlarda sahne sırası, tetikleyici ve çeviri bağlamı bulunur.
- İletişim İstasyonu'ndan gelen ilk haberin başlığı ve ayrıntısı ortak `resources/narrative/news.csv` dosyasına yazıldı. Yeni sahne ve haber satırları bu aşamada yazım taslağıdır. Oyun bağlantıları içerik onayından sonraki uygulama dilimine aittir.

### Öğreticinin kalan kısmı ve Bolo

- Ortak sahne CSV'sine danışman seçiminden ücretli Bolo devrine kadarki öğretici, ilk kazının iki sonucu ve Bolo'nun kazı ile uzay limanı tanışma yolları eklendi. Konut artışında gemiden gelen yeni gruplar, gerçek nüfus ve enerji durumu, Wind Turbine ve Solar Matrix dalları ayrı satırlarda.
- Aynı olaylara bağlı News, Notifications ve seçim tooltip'i metinleri kendi ortak CSV'lerine yazıldı. Kazı ödülleri, Ferrite taşması ve devir bedeli metinlere güncel oyun değerleriyle aktarılacak. Bu geçiş yazım ve çeviri taslağıdır.

### İlk Narrative diliminin oyun bağlantıları

- `Narrative.gd` ortak sahne, haber, bildirim ve tooltip CSV'lerini okur. Oyundaki bu geçiş `text_en` sütununu kullanır. `text_tr` çeviri sütunudur. Kaynak miktarları ve atama ücreti gösterim anında oyun verilerinden gelir.
- `ColonyTutorial.gd` yeni açılışı ilk kamera adımından önce bir kez oynatır ve öğreticideki 46 adımı sahne CSV'sinden okur. Yardımlı yerleşim, nüfus ve enerji durumu, seçilen danışman, Wind Turbine ve Solar Matrix dalları mevcut oyun koşullarına bağlıdır. Gemi arşivi, ilk haber, Ferrite taşması ve kazı bildirimleri de mevcut ekranlarına bağlandı.
- `StoryDialog.gd` The Toppled Stones'un mevcut VSM düğümlerinde CSV metni, seçim etiketi ve gerçek ek ödülü gösterir. Ödül ve kayıt bayraklarını VSM'in mevcut eylemleri işler. İlk kazı sonucu kaydedilir ve kapanmamış Bolo tanışması devamda yeniden açılabilir.
- Bolo'nun kazı ve uzay limanı görüşmeleri ortak sahne CSV'sinden ilerler. Oyuncu seçimleri `YOU` etiketiyle kayda düşer. Öğreticide Bolo'nun atanması mevcut onay panelini açar ve ücret mevcut Government atama işlemiyle ödenir.

Godot çalıştırılmadı.

### Bolo'dan sonra yüzey kazıları ve Ay sinyali

- The Trader's Cache, The Compass Bearer, The Ledger Vault ve The Pale Line için ortak sahne CSV'sine iki dilde metin ve seçimler eklendi. Bronz satışı alıcı seçeneğini açıyor, sandığın durumu Bolo'nun sonraki repliğini değiştiriyor ve The Pale Line ilk kazının kararına göre farklı bir kaynak kullanıyor. Ledger Vault'un taş işaretleri iki dalda da erişilebilir.
- Bolo'nun yüzeye çıkma teklifi, kabul ve erteleme replikleri, Ay sinyalinin Türkçe metni ve The Pale Line'a bağlı ek replik aynı CSV'ye yazıldı. Haber, bildirim ve seçim sonuçları mevcut ortak CSV'lere eklendi. Bu bölüm yazım taslağıdır.

### Demo anlatısı, koloni olayları ve çeviri

- `StoryDialog.gd` yüzey ve Ay kazılarındaki mevcut VSM düğümlerini `story_scenes.csv` satırlarına bağlar. VSM seçim koşulları ve ödülleri yürütmeye devam eder. Bolo'nun teklifi kabul edilene kadar Agents'ta kalır. The Pale Line ölçümü, Ay sinyali sahnesine koşullu bir replik ekler. Burkai, sefer brifingi, gezegen varışı ve demo kapanışı İngilizce ve Türkçe okunabilir.
- `colony_events.csv` 100 minör ve 20 majör olay içerir. Dört danışmanın giriş ve dönüş varyantları `colony_event_advisors.csv` dosyasındadır. Oynanan olaylar kayıt içinde tekrar seçilmez. Majörlerde seçimin etkisi 24 ila 48 ay sonra takip sahnesinde görülür. Çevrimdışı minör olayın ödülü ve danışmanı kaydedilir. Majör olay kararı dönüşte açılır.
- `trade_events.csv` on geçici piyasa olayı içerir. İlk bekleme 12 ila 24 koloni ayı, sonraki ara etkinin bitiminden sonra 12 ila 30 aydır. Piyasa etkisi fiyat hesabına katılır ve Trade tooltip'inde sebebiyle birlikte gösterilir. Haber metinleri tek `news.csv` dosyasındadır. Basın yardımcısı, uygun kamu haberlerine adıyla eklenir.
- Agents ekranı, danışmanın her 50 birikmiş hizmet yılı için kişisel bir konuşma açar. Toplam 40 sahne vardır. Konuşmalar ve hizmet süreleri kayıtla tutulur. Eski kayıtlarda izlenmemiş hizmet süreleri yeniden hesaplanmaz.
- Ayarlar İngilizce ve Türkçe dil seçimi sunar. Haberler, ana bildirimler, başlangıç ve bitiş metinleri, kazı seçimleri, bina ve araştırma açıklamaları ortak CSV'lerden okunur. Oyun içi tekrar eden uyarılar, koşul sona erip geri geldiğinde yeniden görünür. Eski arayüzlerde kod içinde kalan bazı yardımcı metinler İngilizce kalabilir. Godot çalıştırılmadı. Son öğretici turu bu değişikliğe dahil edilmedi.

### Narrative metinlerinin tek kaynağa taşınması

Başlangıç commit'i `f4f8e2a`.

- `Narrative.play()` açılış, gemi arşivi, danışman ve sefer repliklerini ortak sahne tablosundan okur. Eski anlatı kaynakları ve bunları üreten araç kaldırıldı. Eski kayıtların sahne kimlikleri korundu.
- Yüzeydeki beş kazı ve Ay'daki dört kazının replikleri, seçim etiketleri ve özetleri `story_scenes.csv` üzerinden gösterilir. Kazı grafiklerinde seçim koşulları, ödüller, bağlantılar ve kayıt bayrakları korunur.
- `BuildingDef`, `DistrictDef`, `SkillTree` ve `CompanionDef` artık oyuncuya gösterilen metinleri CSV'den alır. Öğretici, Trade, kaynak tooltip'leri ve eski kayıtların kullandığı bildirimler de ilgili tablolara bağlandı. Ödül ve ücret bilgileri oyun verilerinden okunur.
- CSV biçimi ve metin anahtarları kaynak dosyalarından kontrol edildi. Godot çalıştırılmadı. Son öğretici turu bekliyor.

## 29 Kasım 2026

### Öğreticinin sabit Corara yerleşimi

Başlangıç commit'i `a18f7ab`.

- `SessionPrep.tutorial_seed()` Corara'nın 17859 dünya seed'ini üreten `610499359804634315` kodunu kullanır. `TutorialSites.fixed_plan()` altı yüzey işaretini hazır verir. `PlanetaryView._suggest_city_sites()` planı ilk City gösterilmeden kayda yazar. Mevcut kayıtların sakladığı yerleşimler aynı şekilde okunur.
- Godot'ta 41 aday dünya tarandı. Corara'da Residential 4×, Energy 4×, Commercial 5×, Science 5× ve Production 6× değerleri hem yerleştirme anında hem tüm district'ler kurulduktan sonra doğrulandı. Science göl kenarında, Energy türbine uygun dağ sahasında. Beş district de Capital'e karadan bağlanabiliyor.

### Field Lab sonrasında şebeke genişletmesi

- Öğretici Field Lab tamamlanınca Upgrade Tree düğmesini gösterir. Sıradaki adımlar Energy District Lv 2 ve dördüncü Solar Array'dir. Mining Operations ve Production bunları izler. İki enerji adımının İngilizce ve Türkçe replikleri yeni sıraya göre güncellendi.
- `ColonyTutorial.migrate_progress()` eski adım numaralarını kayıt yüklenirken adım kimliklerine çevirir. Field Lab öncesindeki eski enerji adımlarından devam eden oyuncular Science District'e geçer. Bitmiş enerji yükseltmesi ve dördüncü Solar Array yeniden istenmez. Godot çalıştırılmadı.

### Öğretici simülasyonu ve gerçek koloni

- Yeni Oyun ekranında öğretici oynanabilir veya atlanabilir. Simülasyon Corara'nın sabit seed'ini ve yerleşimlerini kullanır. Gerçek koloni ayrı bir seed ile başlar. İlk City'nin yerini oyuncu belirler. City bitince Capital District Lv 2 olur. Etüt Bürosu, İletişim İstasyonu ve Yönetim Binası hazır gelir. Danışman seçimi bundan sonra açılır.
- Gerçek başlangıçta Mining Operations, Trade Access ve Civilization Studies açık gelir. Bu araştırmalar sonraki Science fiyatlarını artırır. Basic Processing oyuncunun kararına bırakılır. Capital bina yuvaları simülasyonda ve gerçek oyunda ilk üç seviye için 2, 4 ve 6'dır.
- Simülasyon kamera kontrolleri, yüzey taraması ve Cradle World ile açılır. Lensler district adımlarıyla görünür. İnşa seçimleri ve Bildirimler sıradaki eylemi vurgular. Araştırma ağacı tüm düğümleri gösterir ve o adımda yalnızca hedef araştırmanın alınmasına izin verir. Diyaloglar ve yeni arayüz metinleri mevcut İngilizce ve Türkçe CSV dosyalarına eklendi.
- Simülasyonda kaynak ihtiyacı Devam Et tooltip'inde görünür. Yalnızca eksik miktar eklenir. İnşa ve ilk Goods çevrimi arasında bütçe planlanırken koloni saati durur. Konut uyarıları için Capital Lv 2'nin simülasyondaki iş gücü bedeli 3.250. Depo dersi 20 Ferrite kapasitesiyle başlayıp 2 Ferrite taşmasını gösterir. Goods Factory'nin simülasyondaki inşaatı 273 Credits ve 55 Ferrite, ilk çevrimi 4 Ferrite'tir.
- Son bölümde 36 Ferrite satılır ve Arkeoloji Bürosu için eksik Goods alınır. Simülasyon Büro inşa edilmeden kapanır. Kazılar ve Bolo gerçek kolonide oyuncunun ilerleyişine bağlıdır. Simülasyon ilerlemesi, araştırmaları ve kaynakları gerçek oyuna aktarılmaz.

## Başka bir AI ile kod incelemesi

Repo kökünde ilk komut dalı ve çalışma ağacını, ayrı `git diff` komutları ise değişiklik gruplarının başlangıç commit’ine göre güncel farklarını gösterir. Bu dosyalarda yeni işler başladıysa inceleme çıktısı onları da kapsar.

```powershell
git status --short --branch
git diff --no-ext-diff aefcf1a12f219165f1e45c2c24d7c8bc7951d168 -- scripts/game/GameState.gd scripts/game/ShipManager.gd scripts/planetary/PlanetaryView.gd scripts/system/HUDManager.gd
git diff --no-ext-diff aefcf1a12f219165f1e45c2c24d7c8bc7951d168 -- scenes/ui/NewGamePanel.tscn scripts/ui/SessionPrep.gd scripts/ui/NewGamePanel.gd scripts/ui/NewGamePreview.gd
git diff --no-ext-diff aefcf1a12f219165f1e45c2c24d7c8bc7951d168 -- scripts/system/MainMenu.gd scripts/system/HUDManager.gd
git diff --no-ext-diff aefcf1a12f219165f1e45c2c24d7c8bc7951d168 -- scripts/game/Location.gd scripts/game/ProductionManager.gd scripts/game/SkillTree.gd scripts/game/balance/BalanceConfig.gd scripts/planetary/TerrainSampler.gd scripts/planetary/PlanetaryView.gd scripts/system/DevConsole.gd
git diff --no-ext-diff 5eed8c0680bfee5184da6f07ec9c92a3088c6b46 -- scenes/ui/components/LeftPanel.tscn scripts/system/NewsFeed.gd scripts/planetary/PlanetaryView.gd
git diff --no-ext-diff 185a44ea1d3c890ad0af6f9845ef535ea5fcae2b -- scripts/planetary/POILayer.gd scripts/planetary/PlanetaryView.gd scripts/system/TooltipManager.gd
git diff --no-ext-diff 81f004ebd39244643ed4006ac478f46e1dc35acc -- scripts/system/Inbox.gd scripts/ui/components/ResourceBar.gd scripts/system/MainMenu.gd
git diff --no-ext-diff 2a47432055cdbccda5f18d91c054658c49a26a4c -- scripts/system/Inbox.gd scripts/system/MainMenu.gd scenes/ui/IntroCard.tscn scripts/ui/IntroCard.gd scripts/ui/IntroCard.gd.uid scripts/ui/SessionPrep.gd scripts/planetary/PlanetaryView.gd scripts/game/PlanetProgress.gd scripts/game/BuildingDef.gd scripts/game/SkillTree.gd scripts/game/GameState.gd scripts/game/balance/BalanceConfig.gd
git diff --no-ext-diff dae9ed2 -- scripts/game/TipZeroLayout.gd scripts/game/SkillTree.gd scripts/game/Settlement.gd scripts/ui/SkillTreeView.gd scripts/system/TutorialManager.gd resources/buildings/cavern_refinery.tres resources/buildings/crater_habitat.tres resources/buildings/helium3_reactor.tres resources/buildings/ion_research_lab.tres resources/buildings/low_gravity_exchange.tres
Get-Content -LiteralPath scripts/game/TipZeroLayout.gd
```

İnceleyen AI’a bu dosyayı ve komutların çıktısını ver. Repo erişimi varsa ilgili çağrıları da açabilir. Kullanılacak talimat aşağıda.

```text
Bu günlüğü bağlam olarak kullan ve Git farkını kaynak kodla karşılaştır.
İnceleme salt okunur. Godot ve testler ekip tarafından ayrıca yürütülecek.

1. Ana menüde ilk yükleme ve başka slota geçme sırasında saved_at bilgisini izle.
   Bekleyen yokluk süresinin kaybolabildiği veya iki kez işlenebildiği bir yol ara.
2. Hazırlıktaki, ana dünya yörüngesindeki ve Ay'a uçan lander kayıtlarını ayrı incele.
   Kısmi ilerlemeyi, Ay'a varış sinyalini ve çevrimdışı döngüden sonraki kaydı izle.
3. Oyuncu HUD'unda Explore gizliyken showcase on/off komutlarının çağrılarına bak.
4. New Game etiketlerini ve her tipin bir sonraki fetih ölçeğini gösteren çizim çağrılarını incele.
   Kilit koşulunu, kaydırıcının hızlı değişimini, sekiz gezegenin önizlemeye özel kalmasını ve dönme animasyonlarını kontrol et.
5. Ana menü ve duraklatma menüsündeki Steam bağlantısını ve ortak çıkış panelini incele.
   Panelden geri dönünce duraklatmanın korunduğunu, çıkış onayında kayıt alındığını ve e-posta alanının pasif olduğunu koddan kontrol et.
6. New Game açıklamalarında satır kaydırmayı ve son tıklanan Dünya veya Ay açıklamasının korunmasını incele.
7. District uzaklık kademesinin en yakın yüzey district’ini ve yerleştirme aralığını kullandığını incele.
   Yerleştirme tooltip’i, mevcut komşuların önceki ve sonraki kademesi ve üretimin aynı konum hesabını kullandığını kontrol et.
8. Aynı tür komşuların ayrı ayrı toplandığını, Capital katkısının ayrı kaldığını ve her katkının açısal Near kademesini kullandığını incele.
9. Rehberin öneri puanında adayın Total değerini ve mevcut district’lerin net Location değişimlerini eşit ağırlıkla topladığını incele.
   Yerleştirme kurallarını karşılayan en iyi örnek noktanın yalnızca harita işaretiyle gösterildiğini kontrol et.
10. Sol panel açıkken görünür haber metninin ve gezegen alanında başlayan sağ tuş hareketinin ilgili kontrole ulaştığını koddan kontrol et.
11. Kazı tooltip’inin ortak kartta doğru durumu ve canlı süreyi gösterdiğini, kazı açılınca veya görünüm kapanınca kaldırıldığını incele.
12. First Residents satırının üretilmediğini ve kayıt silme ile üst bar etiketlerinin medeniyet seviyesini doğru kaynaktan aldığını incele.
13. Eski tutorial görevleri sökülürken final roketi bildiriminin kaldığını, çıkarılan kodun referanslarının temizlendiğini ve eski kayıt alanlarının hâlâ okunduğunu incele.
14. Tip 0 ağacında iki girişin Fuel Processing'de birleştiğini, dıştaki Ay düğümlerinin ayrı alındığını ve eski Recycling seviyeleriyle Ay bina haklarının yeni kayıtta korunduğunu incele.
15. Wonder için City başına sınırın inşaatı da saydığını, yer seçilmeden ödeme alınmadığını ve taşımada seçilen koordinatın ev sahibi district ile hareket ettiğini incele.

Her bulguda önem derecesini, dosya ve satırı, tetikleyen koşulu ve oyuncuya
etkisini ver. Oyun içinde doğrulama isteyen ihtimalleri açıkça belirt.
```

Sonraki kod değişiklikleri için bu dosyaya tarihli bir bölüm ekle. Başlangıç commit’ini, dosya ve fonksiyon adlarını, davranış değişikliğini ve doğrulama durumunu yaz. Değişiklikler commitlenince bitiş commit’ini de kaydet. İki commit’i `git diff <başlangıç> <bitiş> -- <dosyalar>` ile karşılaştırarak o bölümün kod farkını yeniden alabilirsin.
