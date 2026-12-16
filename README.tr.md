# Claude Code NVIDIA Gateway

Claude Code CLI'yi NVIDIA API Catalog üzerindeki modellerle yerel LiteLLM gateway üzerinden macOS ve Windows'ta çalıştırır. Kurulum, Claude Code'un Haiku, Sonnet, Opus ve Fable model rollerini ayrı NVIDIA model alias'larına yönlendirir.

> Topluluk projesidir; Anthropic veya NVIDIA tarafından yayımlanmış resmî entegrasyon değildir. NVIDIA Free Endpoint erişimi, kotaları ve model kullanılabilirliği değişebilir.

> Varsayılan dört modelin NVIDIA Free Endpoint durumu 15 Aralık 2026 tarihinde resmî katalogda kontrol edilmiştir. Ücretsiz endpoint durumu ve limitler NVIDIA tarafından değiştirilebilir.


## Varsayılan model eşleştirmeleri

| Claude Code rolü | LiteLLM alias | NVIDIA model ID | Kullanım amacı |
|---|---|---|---|
| Haiku | `nvidia-haiku` | `nvidia/nemotron-3.5-bolt-e4b` | Hızlı ve hafif işler |
| Sonnet | `nvidia-sonnet` | `z-ai/glm-5.3-flash` | Günlük kodlama ve araç kullanımı |
| Opus | `nvidia-opus` | `stepfun-ai/step-5-preview` | Daha ağır muhakeme ve karmaşık görevler |
| Fable | `nvidia-fable` | `moonshotai/kimi-k3.1-pro` | Uzun süreli agent ve kodlama görevleri |
| Classifier | `nvidia-classifier` | `nvidia/nemotron-3.5-bolt-e4b` | LiteLLM Auto Mode sınıflandırıcısı |

Bu eşleştirmeler pratik görev profili önerileridir; NVIDIA modellerinin Claude Haiku/Sonnet/Opus/Fable ile kalite bakımından eşdeğer olduğu iddiası değildir. Özellikle Step 5 Preview bir preview modelidir. Model ID'leri kurulum sırasında değiştirilebilir.

## Özellikler

- `uv` ve `litellm[proxy]` kurulumu/güncellemesi.
- NVIDIA API anahtarı ve yerel gateway anahtarı için gizli giriş.
- Dört rol için ayrı model ID girişi; classifier/fallback modeli de ayrı seçilebilir.
- LiteLLM YAML ve Claude Code agent ayarlarının otomatik üretilmesi.
- Anthropic Messages isteklerini NVIDIA OpenAI uyumlu Chat Completions endpoint'ine yönlendiren LiteLLM uyumluluk ayarı.
- macOS ve Windows launcher'ları.
- Gateway sağlık kontrolü ve isteğe bağlı gerçek API testi.
- Normal `claude`, `~/.claude/settings.json`, proje `.claude` dosyaları, MCP sunucuları, skills ve subagent yapılandırmaları değiştirilmez.

## Gereksinimler

- macOS veya Windows 10/11 (PowerShell 5.1+).
- `claude` komutuyla erişilebilen Claude Code CLI 2.1.321 veya üzeri (Fable rolü için gereklidir).
- NVIDIA API Catalog'dan alınmış API anahtarı.
- İnternet bağlantısı.

## Kurulum

### macOS

```bash
git clone https://github.com/OWNER/claude-code-nvidia.git
cd claude-code-nvidia
chmod +x install.sh
./install.sh
```

### Windows PowerShell

```powershell
git clone https://github.com/OWNER/claude-code-nvidia.git
cd claude-code-nvidia
Set-ExecutionPolicy -Scope Process Bypass
.\install.ps1
```

Kurulum sırasıyla şunları ister:

1. Yerel LiteLLM gateway anahtarı: Kendin belirtebilirsin; boş bırakıp Enter tuşuna basarsan kriptografik olarak güvenli 32 byte rastgele anahtar otomatik üretilir. Mevcut kurulumda Enter yeni anahtar üretir; eski anahtarı korumak için `KEEP` yaz.
2. NVIDIA API anahtarı (gerçek ve geçerli NVIDIA anahtarı olmalıdır).
3. Haiku, Sonnet, Opus ve Fable için NVIDIA model ID'leri (varsayılanları kabul etmek için Enter).
4. Classifier/fallback model ID'si.
5. NVIDIA API base URL'si (varsayılan `https://integrate.api.nvidia.com/v1`).

Anahtar girişleri ekranda görünmez. Yeniden kurulumda mevcut anahtarları korumak için ilgili soruda Enter'a basılabilir. Model ID'leri her kurulumda varsayılan değerlerle doldurulur; istenirse değiştirilebilir. Fable/Opus/Sonnet/Haiku ailelerinin Claude Code tarafından gönderilebilen canonical ID'leri de LiteLLM'de ilgili NVIDIA modeline eşlenir.

## Kullanım

Varsayılan olarak Sonnet rolü başlatılır:

```bash
claude-nvidia
claude-nvidia --continue
claude-nvidia --resume
```

Rol seçimi:

```bash
claude-nvidia --model haiku
claude-nvidia --model sonnet
claude-nvidia --model opus
claude-nvidia --model fable
```

### Subagent model seçimi ve model mirası

Dört rolün eşleştirmesi Claude Code'a ayrı ayrı verilir. Böylece ana oturumun modeli, alt ajanların modelini kilitlemez:

- Ana oturumu `claude-nvidia --model fable` ile başlatırsan ana agent `nvidia-fable` kullanır.
- Ana agent bir Agent çağrısında `model: opus` seçerse alt agent `nvidia-opus` kullanır.
- `model: sonnet` ve `model: haiku` sırasıyla `nvidia-sonnet` ve `nvidia-haiku` rotalarına gider.
- `model: inherit` veya model alanı olmayan alt agent, parent agent'ın modelini devralır. Bu kural iç içe (nested) subagent'lar için de geçerlidir.

Örnek özel agent tanımı (`.claude/agents/architecture-reviewer.md`):

```yaml
---
name: architecture-reviewer
description: Karmaşık mimari kararları ve tasarım risklerini inceler.
model: opus
---
Kod tabanını incele, mimari riskleri ve uygulanabilir önerileri raporla.
```

Claude'un Agent aracını çağırırken gönderdiği `model` parametresi, agent dosyasındaki `model` alanından önce gelir. Sonrasında agent tanımı, `CLAUDE_CODE_SUBAGENT_MODEL` ve en son parent model uygulanır. Bu nedenle kurulum özellikle `CLAUDE_CODE_SUBAGENT_MODEL_FORCE=1` ayarlamaz; bu zorlayıcı ayar agent'ın kendi model tercihini devre dışı bırakır.

Claude Code'un yerleşik Explore agent'ı da gateway oturumunda özel davranır: ana oturum Fable iken Explore, gateway üzerinden `opus` alias'ına çözümlenebilir. Böylece `ANTHROPIC_DEFAULT_OPUS_MODEL=nvidia-opus` eşleştirmesiyle Opus rotasına gider. Çalışan alt ajanların modelini `/tasks` ekranından doğrulayabilirsin.

Resmî davranış: [Claude Code subagents](https://code.claude.com/docs/en/sub-agents) ve [model configuration](https://code.claude.com/docs/en/model-config).

Normal `claude` komutu değiştirilmez; NVIDIA gateway yalnızca `claude-nvidia` launcher'ı ile kullanılır.

## Fable model hatası ve gateway model kontrolü

Claude Code bir aile alias'ını (ör. `--model fable`) bazı sürümlerde gateway'e `claude-fable-5` gibi canonical bir model ID olarak gönderebilir. Bu nedenle kurulum hem `nvidia-fable` alias'ını hem de `claude-fable-5` / `claude-fable-5-1` / `claude-fable-5-2` ID'lerini Kimi K3.1 Pro'ya yönlendirir. Aynı uyumluluk Opus, Sonnet ve Haiku için de sağlanır.

Model listesini doğrula:

```bash
claude-nvidia models
```

Listede `nvidia-fable` ve `claude-fable-5` satırları `[OK]` görünmelidir. Eksikse yapılandırmayı yüklemek için:

```bash
claude-nvidia restart
claude-nvidia models
claude-nvidia --model fable
```

`--model fable` Claude Code aile seçimidir. `nvidia-fable` LiteLLM gateway model ID'sidir; aile alias'ı ile gateway ID'sini karıştırmamak gerekir.

## Kontrol ve yönetim

```bash
claude-nvidia start
claude-nvidia doctor
claude-nvidia doctor --api-test
claude-nvidia logs
claude-nvidia stop
```

`doctor --api-test`, Sonnet rotasına gerçek bir NVIDIA inference isteği gönderir ve API kotası tüketir.

## Oluşturulan dosyalar

`~/.config/claude-nvidia/`

- `secrets.json`: NVIDIA API ve yerel LiteLLM anahtarları.
- `litellm.yaml`: Beş LiteLLM model alias'ı ve gateway ayarları. İçindeki `use_chat_completions_url_for_anthropic_messages: true` ayarı, Claude Code'un `/v1/messages` isteklerini NVIDIA tarafında desteklenen `/v1/chat/completions` endpoint'ine yönlendirir.
- `agent-settings.json`: Yerel gateway adresi ve Claude Code'un dört rol eşleştirmesi.
- LiteLLM `model_list`, hem `nvidia-*` alias'larını hem de Claude Code'un gateway'e gönderebildiği canonical `claude-*` model ID'lerini içerir. Claude Code özel `ANTHROPIC_BASE_URL` kullanırken bazı sürümlerde `ANTHROPIC_DEFAULT_*_MODEL` değerleri yerine ailelerin kendi canonical model ID'lerini gönderebildiğinden, kurulum bu canonical ID'leri de aynı NVIDIA modeline yönlendirir. Örneğin Fable isteği `claude-fable-5` olarak gelirse Kimi K3.1 Pro'ya yönlendirilir; `nvidia-fable` alias'ı da doğrudan model seçimi ve gateway kontrolü için korunur.

Launcher, ayar dosyasını `claude --settings` ile yalnızca başlatılan oturuma verir. Kullanıcının veya projenin mevcut ayar dosyalarına yazmaz. Mevcut MCP yapılandırmaları bu proje tarafından silinmez veya yeniden oluşturulmaz.

## İsteğe bağlı proje agent dosyaları

Kurulum sonunda `Create optional architecture/review/planning agents... [y/N]` sorusu gösterilir. `y` yanıtı verirsen proje kök dizini sorulur (varsayılan mevcut dizin) ve yalnızca proje içindeki `.claude/agents/` klasörüne şu üç dosya oluşturulur: `architecture-reviewer.md` (`model: opus`), `code-reviewer.md` (`model: sonnet`) ve `implementation-planner.md` (`model: opus`). Planner, Superpowers writing-plans akışıyla birlikte kullanılabilecek şekilde salt-okunur plan üretir. Var olan dosyalar değiştirilmez; aynı isimde dosya varsa atlanır. `~/.claude/` altındaki global ayarlara ve normal `claude` komutuna dokunulmaz.

## Auto Mode uyarısı

LiteLLM yapılandırması `safeguards_classifier_model: nvidia-classifier` ayarını içerir. Bu, Auto Mode'un çalıştığını tek başına kanıtlamaz. Seçilen classifier modelinin LiteLLM'in beklediği sınıflandırma yanıtını ürettiği ve Claude Code'un `/status` ekranında Auto Mode sunucusunu etkin gördüğü doğrulanmalıdır. Classifier çağrıları ek NVIDIA kotası tüketebilir. Doğrulama yapılmadıysa Manual permission mode kullanın.

## Güvenlik

- Anahtarlar repo dışında tutulur.
- macOS'ta config/state klasörleri `700`, secret/config dosyaları `600` izinleriyle yazılır.
- Windows'ta config/state klasörlerine ve secret dosyasına mevcut kullanıcı ACL'i uygulanır.
- Gateway yalnızca `127.0.0.1:4000` üzerinde dinler.
- Port 4000'deki bilinmeyen süreç otomatik sonlandırılmaz.
- `secrets.json` dosyasını Git'e eklemeyin veya paylaşmayın.
- Logları paylaşmadan önce hassas bilgileri kontrol edin.

## Kaldırma

Önce:

```bash
claude-nvidia stop
```

macOS:

```bash
rm -f ~/.local/bin/claude-nvidia
rm -rf ~/.config/claude-nvidia ~/.local/state/claude-nvidia
```

Windows PowerShell:

```powershell
Remove-Item "$HOME\.local\bin\claude-nvidia.ps1","$HOME\.local\bin\claude-nvidia.cmd" -ErrorAction SilentlyContinue
Remove-Item "$HOME\.config\claude-nvidia","$HOME\.local\state\claude-nvidia" -Recurse -Force
```

`uv` ve LiteLLM otomatik kaldırılmaz; başka projeler kullanıyor olabilir.

## Kaynaklar

- [NVIDIA API Catalog](https://build.nvidia.com/models)
- [Nemotron 3.5 Bolt E4B](https://build.nvidia.com/nvidia/nemotron-3.5-bolt-e4b)
- [GLM 5.3 Flash](https://build.nvidia.com/z-ai/glm-5-3-flash/build)
- [Step 5 Preview](https://build.nvidia.com/stepfun-ai/step-5-preview)
- [Kimi K3.1 Pro](https://build.nvidia.com/moonshotai/kimi-k3_1-pro/build)
- [Claude Code model configuration](https://support.claude.com/en/articles/11940350-claude-code-model-configuration)
- [LiteLLM Claude Code Auto Mode](https://docs.litellm.ai/docs/claude_code_auto_mode)
- [LiteLLM Claude Code integration](https://docs.litellm.ai/docs/integrations/coding_tools/claude_code)
