--[[ MULTILOADER_V6_MARKER
    MultiLoader v6 (revisión v6.4: correcciones de la auditoría técnica)

    Motor
    - Autoejecución interna: scripts por juego (PlaceId/GameId) y scripts globales ("*")
    - Se vuelve a cargar tras teletransportes (queue_on_teleport) y puede vigilar scripts
    - Compatibilidad: alias de funciones faltantes, aviso de funciones que tu executor
      no tiene, traducción de errores y espera de personaje
    - Rejoin automático por desconexión o por fallo de ejecución, con límite de intentos

    Rendimiento
    - Niveles 1/2/3 (completo, farm/AFK, ultra), FPS boost, FPS y ping en vivo
    Idiomas: español, English, Tiếng Việt, Português

    Interfaz
    - 3 temas (Cristal, Oscuro, Logo), menú de inicio con perfil, juego, scripts y registro
    - Se minimiza sola al terminar de cargar (configurable)
    - Escala automática para móvil
    - RightShift oculta/muestra; el botón flotante reabre la ventana
    - La X cierra la ventana pero el rejoin y la autoejecución siguen activos

    Revisión v6.4 (novedades)
    - Varias cuentas: cada cuenta (UserId) tiene su configuración, estadísticas, guard de rejoin y
      monedas propias (MultiLoader/account_<id>.json). Juegos y scripts se comparten
      (MultiLoader_config.json) y se fusionan sin pisar lo que editó otra cuenta
    - Avisos por webhook, fusible de scripts, rejoin por congelamiento, reinicio programado,
      anti-AFK, detección de autoejecución externa, espera por condición (waitFor) y
      aviso de script actualizado o descarga sospechosa

    Índice de secciones (buscar el título con Ctrl+F)
    Ajustes fijos · Idiomas (I18N) · Registro · Configuración · Compatibilidad · Descarga y caché ·
    Avisos por webhook · Interfaces nuevas · Persistencia · Ejecución con reintentos · Rejoin ·
    Motor de ejecución (lista, vigilante) · Anti-AFK · Métricas · Congelamiento y reinicio programado ·
    Rendimiento · Monedas y farm · Interfaz (temas, widgets, Inicio, Scripts, Rendimiento,
    Monedas, Ajustes, ventana principal) · Resumen periódico · Inicio
]]

if not game:IsLoaded() then game.Loaded:Wait() end

local Players         = game:GetService("Players")
local HttpService     = game:GetService("HttpService")
local UIS             = game:GetService("UserInputService")
local TweenService    = game:GetService("TweenService")
local GuiService      = game:GetService("GuiService")
local TeleportService = game:GetService("TeleportService")
while not Players.LocalPlayer do task.wait() end
local LP = Players.LocalPlayer
local ACCOUNT_ID = tostring(LP.UserId) -- cada cuenta tiene su propia configuración, guard y monedas

local env = (type(getgenv) == "function" and getgenv()) or _G
env.__LOADER_STATE = env.__LOADER_STATE or {}
local state = env.__LOADER_STATE

-- Limpiar versiones anteriores y marcar esta como la instancia activa
if env.__ML_CLEANUP then pcall(env.__ML_CLEANUP) end
if env.__LOADER_CLEANUP then pcall(env.__LOADER_CLEANUP) end
env.__ML_INSTANCE = (tonumber(env.__ML_INSTANCE) or 0) + 1
local INSTANCE = env.__ML_INSTANCE
local function alive() return env.__ML_INSTANCE == INSTANCE end

---------------------------------------------------------------------
-- Ajustes fijos
---------------------------------------------------------------------
local MARKER             = "MULTILOADER_V6_MARKER"
local FILE               = "MultiLoader_config.json"
local BACKUP             = "MultiLoader_backup.json"
local CACHE_DIR          = "MultiLoader_cache"
local GUARD_DIR          = "MultiLoader"
local GUARD_FILE         = "MultiLoader/rejoin_guard_" .. ACCOUNT_ID .. ".json"
local ACCOUNT_FILE       = "MultiLoader/account_" .. ACCOUNT_ID .. ".json"
local MAX_DOWNLOAD_TRIES = 3
local MAX_RUN_TRIES      = 3
local HTTP_TIMEOUT       = 15
local GRACE              = 6
local CHECK_TIMEOUT      = 12
local MAX_LOG            = 120
local GUARD_WINDOW       = 600   -- segundos para contar intentos de rejoin
local LIM = {
    WARMUP = 2.5,  -- espera inicial para que el autoexec del executor termine de cargar
    WATCH_COOLDOWN = 20,  -- segundos mínimos entre relanzamientos del vigilante por script
    WATCH_MAX = 5,  -- relanzamientos máximos del vigilante por script
    REJOIN_RELEASE = 25,  -- segundos para liberar el control de rejoin si no pasó nada
    TP_WINDOW = 30,        -- si pasado este tiempo seguimos en el mismo servidor, el teletransporte falló
    CANCEL_COOLDOWN = 30,  -- tras cancelar un rejoin no se vuelve a programar de inmediato
    WAITFOR_MAX = 45,  -- segundos máximos esperando la condición "waitFor" de un script
}

local function clamp(n, a, b) return math.max(a, math.min(b, n)) end

---------------------------------------------------------------------
-- Idiomas: español, English, Tiếng Việt, Português
---------------------------------------------------------------------
local LANGS = { "es", "en", "vi", "pt" }
local LANG_NAMES = { es = "Español", en = "English", vi = "Tiếng Việt", pt = "Português" }
local LANG = "es"
local I18N = { es = {}, en = {}, vi = {}, pt = {} }

local function K(key, es, en, vi, pt)
    I18N.es[key], I18N.en[key], I18N.vi[key], I18N.pt[key] = es, en, vi, pt
end

local function T(key, ...)
    local s = (I18N[LANG] and I18N[LANG][key]) or I18N.es[key] or key
    if select("#", ...) > 0 then
        local ok, r = pcall(string.format, s, ...)
        if ok then return r end
    end
    return s
end

local function setLang(code)
    if I18N[code] then LANG = code else LANG = "es" end
end

-- Motor: mensajes del registro
K("e.save_fail", "No se pudo guardar el archivo (queda solo en memoria)", "Could not save the file (kept in memory only)", "Không thể lưu tệp (chỉ giữ trong bộ nhớ)", "Não foi possível salvar o arquivo (mantido só na memória)")
K("e.preflight", "[%s] usa funciones que tu executor no tiene: %s", "[%s] uses functions your executor does not have: %s", "[%s] dùng các hàm mà executor của bạn không có: %s", "[%s] usa funções que o seu executor não tem: %s")
K("e.dl_fail", "[%s] descarga falló (%d/%d): %s", "[%s] download failed (%d/%d): %s", "[%s] tải xuống thất bại (%d/%d): %s", "[%s] falha no download (%d/%d): %s")
K("e.dl_cache", "[%s] usando la última copia local guardada", "[%s] using the last saved local copy", "[%s] đang dùng bản sao cục bộ đã lưu gần nhất", "[%s] usando a última cópia local salva")
K("e.persist_ok", "El loader se volverá a cargar tras el teletransporte", "The loader will reload after the teleport", "Loader sẽ được tải lại sau khi dịch chuyển", "O loader será recarregado após o teletransporte")
K("e.char_slow", "El personaje tardó en cargar; se ejecuta igualmente", "The character took too long to load; running anyway", "Nhân vật tải quá lâu; vẫn tiếp tục chạy", "O personagem demorou a carregar; executando mesmo assim")
K("e.pre_invalid", "[%s] código previo inválido: %s", "[%s] invalid pre-code: %s", "[%s] mã tiền xử lý không hợp lệ: %s", "[%s] código prévio inválido: %s")
K("e.pre_err", "[%s] error en código previo: %s", "[%s] error in pre-code: %s", "[%s] lỗi trong mã tiền xử lý: %s", "[%s] erro no código prévio: %s")
K("e.skip_running", "[%s] ya se está ejecutando, se omite", "[%s] is already running, skipped", "[%s] đang chạy rồi, bỏ qua", "[%s] já está em execução, ignorado")
K("e.skip_active", "[%s] ya está activo, se omite", "[%s] is already active, skipped", "[%s] đã hoạt động, bỏ qua", "[%s] já está ativo, ignorado")
K("e.cancel_dl", "[%s] no se pudo descargar, se cancela", "[%s] could not be downloaded, cancelled", "[%s] không tải được, đã hủy", "[%s] não pôde ser baixado, cancelado")
K("e.cancel_file", "[%s] no se encontró el archivo local, se cancela", "[%s] local file not found, cancelled", "[%s] không tìm thấy tệp cục bộ, đã hủy", "[%s] arquivo local não encontrado, cancelado")
K("e.syntax", "[%s] error de sintaxis: %s", "[%s] syntax error: %s", "[%s] lỗi cú pháp: %s", "[%s] erro de sintaxe: %s")
K("e.run_late", "[%s] error durante la ejecución: %s | %s", "[%s] error while running: %s | %s", "[%s] lỗi khi đang chạy: %s | %s", "[%s] erro durante a execução: %s | %s")
K("e.run_err", "[%s] error (%d/%d): %s | %s", "[%s] error (%d/%d): %s | %s", "[%s] lỗi (%d/%d): %s | %s", "[%s] erro (%d/%d): %s | %s")
K("e.run_ok", "[%s] iniciado correctamente", "[%s] started successfully", "[%s] khởi động thành công", "[%s] iniciado com sucesso")
K("e.no_gui", "[%s] no apareció interfaz nueva (%d/%d), reintentando", "[%s] no new interface appeared (%d/%d), retrying", "[%s] không có giao diện mới xuất hiện (%d/%d), đang thử lại", "[%s] nenhuma interface nova apareceu (%d/%d), tentando de novo")
K("e.run_fail", "[%s] no logró iniciar", "[%s] failed to start", "[%s] không thể khởi động", "[%s] não conseguiu iniciar")
K("e.rj_notstart", "No se pudo iniciar el rejoin: %s", "Could not start the rejoin: %s", "Không thể bắt đầu rejoin: %s", "Não foi possível iniciar o rejoin: %s")
K("e.rj_same", "Volviendo al mismo servidor...", "Returning to the same server...", "Đang quay lại cùng máy chủ...", "Voltando ao mesmo servidor...")
K("e.rj_new", "Entrando a un servidor nuevo...", "Joining a new server...", "Đang vào máy chủ mới...", "Entrando em um servidor novo...")
K("e.rj_limit", "Rejoin automático detenido: %d intentos en %d min (%s)", "Auto rejoin stopped: %d attempts in %d min (%s)", "Đã dừng rejoin tự động: %d lần thử trong %d phút (%s)", "Rejoin automático parado: %d tentativas em %d min (%s)")
K("e.rj_sched", "Rejoin programado: %s", "Rejoin scheduled: %s", "Đã lên lịch rejoin: %s", "Rejoin agendado: %s")
K("e.rj_count", "Reconectando en %ds - %s", "Reconnecting in %ds - %s", "Kết nối lại sau %ds - %s", "Reconectando em %ds - %s")
K("e.rj_cancel", "Rejoin cancelado", "Rejoin cancelled", "Đã hủy rejoin", "Rejoin cancelado")
K("e.dc", "Desconexión detectada: %s", "Disconnection detected: %s", "Phát hiện mất kết nối: %s", "Desconexão detectada: %s")
K("e.tp_failed", "El teletransporte falló: %s", "The teleport failed: %s", "Dịch chuyển thất bại: %s", "O teletransporte falhou: %s")
K("e.busy", "Ya hay una ejecución en curso", "A run is already in progress", "Đang có một lượt chạy khác", "Já existe uma execução em andamento")
K("e.run_done", "Ejecución terminada", "Run finished", "Đã chạy xong", "Execução concluída")
K("e.watch", "[%s] su interfaz desapareció, reejecutando (%d/5)", "[%s] its interface disappeared, re-running (%d/5)", "[%s] giao diện đã biến mất, đang chạy lại (%d/5)", "[%s] a interface sumiu, executando de novo (%d/5)")
K("e.watch_limit", "[%s] el vigilante agotó los %d intentos y se desactiva para este script", "[%s] the watcher used all %d attempts and is now off for this script", "[%s] bộ giám sát đã dùng hết %d lần thử và tắt cho script này", "[%s] o vigia esgotou as %d tentativas e foi desativado para este script")
K("e.external", "[%s] ya fue lanzado por el executor (autoejecución externa), se omite", "[%s] was already launched by the executor (external autoexec), skipped", "[%s] đã được executor khởi chạy (autoexec bên ngoài), bỏ qua", "[%s] já foi iniciado pelo executor (autoexec externo), ignorado")
K("e.fuse_skip", "[%s] fusible activo: falló %d veces seguidas, se omite (pruébalo a mano para reactivarlo)", "[%s] fuse tripped: failed %d times in a row, skipped (test it by hand to re-enable)", "[%s] cầu chì đã ngắt: lỗi %d lần liên tiếp, bỏ qua (hãy thử thủ công để bật lại)", "[%s] fusível ativo: falhou %d vezes seguidas, ignorado (teste manualmente para reativar)")
K("e.fuse_trip", "[%s] fusible: falló %d veces seguidas, se desactiva hasta que lo pruebes a mano", "[%s] fuse: failed %d times in a row, disabled until you test it by hand", "[%s] cầu chì: lỗi %d lần liên tiếp, đã tắt cho đến khi bạn thử thủ công", "[%s] fusível: falhou %d vezes seguidas, desativado até você testar manualmente")
K("e.updated", "[%s] el script cambió respecto a la copia local (%d → %d bytes)", "[%s] the script changed compared to the local copy (%d → %d bytes)", "[%s] script đã thay đổi so với bản sao cục bộ (%d → %d byte)", "[%s] o script mudou em relação à cópia local (%d → %d bytes)")
K("e.dl_short", "[%s] la descarga es sospechosamente corta (%d vs %d bytes), se usa la copia local", "[%s] the download is suspiciously short (%d vs %d bytes), using the local copy", "[%s] bản tải về ngắn bất thường (%d so với %d byte), dùng bản sao cục bộ", "[%s] o download está suspeitosamente curto (%d vs %d bytes), usando a cópia local")
K("e.waitfor", "[%s] esperando a que exista '%s'...", "[%s] waiting for '%s' to exist...", "[%s] đang chờ '%s' xuất hiện...", "[%s] aguardando '%s' existir...")
K("e.waitfor_to", "[%s] '%s' no apareció a tiempo, se ejecuta igualmente", "[%s] '%s' did not appear in time, running anyway", "[%s] '%s' không xuất hiện kịp, vẫn chạy", "[%s] '%s' não apareceu a tempo, executando mesmo assim")
K("e.freeze", "Posible congelamiento: %s", "Possible freeze: %s", "Có thể bị treo: %s", "Possível travamento: %s")
K("e.reason_freeze", "congelamiento (FPS %d)", "freeze (FPS %d)", "treo (FPS %d)", "travamento (FPS %d)")
K("e.reason_mem", "memoria alta (%d MB)", "high memory (%d MB)", "bộ nhớ cao (%d MB)", "memória alta (%d MB)")
K("e.reason_sched", "reinicio programado", "scheduled restart", "khởi động lại theo lịch", "reinício agendado")
K("e.sched", "Reinicio programado tras %s de sesión", "Scheduled restart after %s of session", "Khởi động lại theo lịch sau %s phiên", "Reinício agendado após %s de sessão")
K("wh.report", "Resumen: sesión %s | FPS %d | ping %d | memoria %d MB", "Summary: session %s | FPS %d | ping %d | memory %d MB", "Tóm tắt: phiên %s | FPS %d | ping %d | bộ nhớ %d MB", "Resumo: sessão %s | FPS %d | ping %d | memória %d MB")
K("wh.test", "Prueba de MultiLoader: el webhook funciona", "MultiLoader test: the webhook works", "Thử MultiLoader: webhook hoạt động", "Teste do MultiLoader: o webhook funciona")
K("tl.hook_sent", "Prueba enviada al webhook", "Test sent to the webhook", "Đã gửi thử tới webhook", "Teste enviado ao webhook")
K("tl.hook_off", "Escribe primero una URL https de webhook", "Enter an https webhook URL first", "Hãy nhập URL webhook https trước", "Digite primeiro uma URL https de webhook")
K("tl.log_saved", "Registro guardado en %s", "Log saved to %s", "Đã lưu nhật ký vào %s", "Registro salvo em %s")
K("tl.log_fail", "No se pudo guardar el registro", "Could not save the log", "Không thể lưu nhật ký", "Não foi possível salvar o registro")
K("tool.hooktest", "Probar webhook", "Test webhook", "Thử webhook", "Testar webhook")
K("tool.savelog", "Guardar registro", "Save log", "Lưu nhật ký", "Salvar registro")
K("set.sec_adv", "AVANZADO", "ADVANCED", "NÂNG CAO", "AVANÇADO")
K("set.afk", "Anti-AFK", "Anti-AFK", "Chống AFK", "Anti-AFK")
K("set.afk_d", "Evita la expulsión por inactividad", "Prevents idle kicks", "Tránh bị kick vì không hoạt động", "Evita expulsão por inatividade")
K("set.ext", "Detectar autoejecución externa", "Detect external autoexec", "Phát hiện autoexec bên ngoài", "Detectar autoexec externo")
K("set.ext_d", "No duplica scripts que el executor ya lanzó", "Skips scripts the executor already launched", "Không chạy lại script executor đã chạy", "Não duplica scripts que o executor já iniciou")
K("set.fuse", "Fusible de scripts", "Script fuse", "Cầu chì script", "Fusível de scripts")
K("set.fuse_d", "Desactiva un script que falla varias veces", "Disables a script that keeps failing", "Tắt script lỗi nhiều lần liên tiếp", "Desativa um script que falha várias vezes")
K("set.fuse_n", "Fallos para el fusible", "Fuse failures", "Số lỗi để ngắt", "Falhas para o fusível")
K("set.fuse_n_d", "Fallos seguidos antes de omitirlo", "Failures in a row before skipping", "Số lỗi liên tiếp trước khi bỏ qua", "Falhas seguidas antes de ignorar")
K("set.freeze", "Rejoin por congelamiento", "Rejoin on freeze", "Rejoin khi bị treo", "Rejoin por travamento")
K("set.freeze_d", "Si el FPS se queda en casi 0", "If FPS stays near zero", "Nếu FPS gần như bằng 0", "Se o FPS ficar quase em zero")
K("set.freeze_m", "Minutos de congelamiento", "Freeze minutes", "Phút bị treo", "Minutos de travamento")
K("set.freeze_m_d", "Tiempo con FPS bajo antes de reconectar", "Time at low FPS before reconnecting", "Thời gian FPS thấp trước khi kết nối lại", "Tempo com FPS baixo antes de reconectar")
K("set.sched", "Reinicio programado", "Scheduled restart", "Khởi động lại theo lịch", "Reinício agendado")
K("set.sched_d", "Reconecta cada cierto tiempo (limpia memoria)", "Reconnects periodically (frees memory)", "Kết nối lại định kỳ (giải phóng bộ nhớ)", "Reconecta periodicamente (libera memória)")
K("set.sched_h", "Horas entre reinicios", "Hours between restarts", "Giờ giữa các lần khởi động lại", "Horas entre reinícios")
K("set.sched_h_d", "Tiempo de sesión antes de reconectar", "Session time before reconnecting", "Thời gian phiên trước khi kết nối lại", "Tempo de sessão antes de reconectar")
K("set.sec_hook", "AVISOS (WEBHOOK)", "ALERTS (WEBHOOK)", "THÔNG BÁO (WEBHOOK)", "AVISOS (WEBHOOK)")
K("set.hook", "Enviar avisos", "Send alerts", "Gửi thông báo", "Enviar avisos")
K("set.hook_d", "Fallos, límites de rejoin y desconexiones", "Failures, rejoin limits and disconnections", "Lỗi, giới hạn rejoin và mất kết nối", "Falhas, limites de rejoin e desconexões")
K("set.hook_url", "URL del webhook (https)", "Webhook URL (https)", "URL webhook (https)", "URL do webhook (https)")
K("set.hook_l", "Webhook", "Webhook", "Webhook", "Webhook")
K("set.label", "Nombre de la cuenta", "Account name", "Tên tài khoản", "Nome da conta")
K("set.label_ph", "Ej: Cuenta 7 (sale en los avisos)", "e.g. Account 7 (shown in alerts)", "VD: Tài khoản 7 (hiện trong thông báo)", "Ex: Conta 7 (aparece nos avisos)")
K("set.report", "Resumen de monedas (min)", "Currency summary (min)", "Tóm tắt tiền tệ (phút)", "Resumo de moedas (min)")
K("set.report_d", "0 = apagado; envía monedas y rendimiento", "0 = off; sends currencies and performance", "0 = tắt; gửi tiền tệ và hiệu năng", "0 = desligado; envia moedas e desempenho")
K("set.sec_acct", "CUENTA", "ACCOUNT", "TÀI KHOẢN", "CONTA")
K("set.acct_info", "ID %s - ajustes, estadísticas y monedas propios", "ID %s - own settings, stats and currencies", "ID %s - cài đặt, thống kê và tiền tệ riêng", "ID %s - ajustes, estatísticas e moedas próprios")
K("sc.sig_ph", "Marca/GUI (opcional)", "GUI/global mark (optional)", "Dấu/GUI (tùy chọn)", "Marca/GUI (opcional)")
K("sc.wait_ph", "Esperar a...", "Wait for...", "Chờ...", "Aguardar...")
K("sc.tag_fuse", "[fusible]", "[fuse]", "[cầu chì]", "[fusível]")
K("sc.tag_stat", "%d ok / %d err", "%d ok / %d err", "%d ok / %d lỗi", "%d ok / %d err")
K("e.external_why", "[%s] coincidencia de autoejecución: %s", "[%s] autoexec match: %s", "[%s] khớp autoexec: %s", "[%s] correspondência de autoexec: %s")
K("e.external_fail", "[%s] hubo un fallo reciente: no se omite aunque exista una interfaz parecida", "[%s] there was a recent failure: not skipped even though a similar interface exists", "[%s] vừa có lỗi: không bỏ qua dù đã có giao diện tương tự", "[%s] houve uma falha recente: não é ignorado mesmo havendo uma interface parecida")
K("e.tp_timeout", "El teletransporte no ocurrió tras %d s, se retoma la vigilancia normal", "The teleport did not happen after %d s, normal monitoring resumes", "Chưa dịch chuyển sau %d giây, tiếp tục giám sát bình thường", "O teletransporte não ocorreu após %d s, a vigilância normal é retomada")
K("e.busy_queued", "Hay una ejecución en curso: la tuya queda en cola", "A run is in progress: yours is queued", "Đang có lượt chạy: lượt của bạn được xếp hàng", "Há uma execução em andamento: a sua ficou na fila")
K("set.curov", "Monedas propias en este juego", "Own currencies in this game", "Tiền tệ riêng cho game này", "Moedas próprias neste jogo")
K("set.curov_d", "Esta cuenta rastrea su propia lista de monedas", "This account tracks its own currency list", "Tài khoản này theo dõi danh sách tiền tệ riêng", "Esta conta rastreia a sua própria lista de moedas")
K("tab.extras", "Extras", "Extras", "Tiện ích", "Extras")
K("ex.sec_click", "AUTOCLICKER", "AUTOCLICKER", "TỰ ĐỘNG CLICK", "AUTOCLICKER")
K("ex.click", "Autoclicker", "Autoclicker", "Tự động click", "Autoclicker")
K("ex.click_d", "Clic automático muy rápido (se activa con una tecla)", "Very fast automatic clicking (toggled with a key)", "Click tự động rất nhanh (bật/tắt bằng phím)", "Clique automático muito rápido (ativado com uma tecla)")
K("ex.cps", "Clics por segundo", "Clicks per second", "Số click mỗi giây", "Cliques por segundo")
K("ex.cps_d", "De 5 a 200", "From 5 to 200", "Từ 5 đến 200", "De 5 a 200")
K("ex.mode", "Posición", "Position", "Vị trí", "Posição")
K("ex.mode_d", "Dónde hace clic", "Where it clicks", "Nơi click", "Onde clica")
K("ex.m_mouse", "Mouse", "Mouse", "Chuột", "Mouse")
K("ex.m_center", "Centro", "Center", "Giữa", "Centro")
K("ex.m_fixed", "Fijo", "Fixed", "Cố định", "Fixo")
K("ex.button", "Botón", "Button", "Nút", "Botão")
K("ex.button_d", "Botón del mouse", "Mouse button", "Nút chuột", "Botão do mouse")
K("ex.b_left", "Izq.", "Left", "Trái", "Esq.")
K("ex.b_right", "Der.", "Right", "Phải", "Dir.")
K("ex.key", "Tecla", "Hotkey", "Phím", "Tecla")
K("ex.key_d", "Activa y desactiva el autoclicker", "Turns the autoclicker on and off", "Bật và tắt tự động click", "Liga e desliga o autoclicker")
K("ex.key_press", "Pulsa una tecla...", "Press a key...", "Nhấn một phím...", "Pressione uma tecla...")
K("ex.point", "Punto fijo", "Fixed point", "Điểm cố định", "Ponto fixo")
K("ex.point_d", "%s", "%s", "%s", "%s")
K("ex.point_none", "Sin definir", "Not set", "Chưa đặt", "Não definido")
K("ex.point_btn", "Fijar", "Set", "Đặt", "Definir")
K("ex.point_wait", "Haz clic en el juego...", "Click in the game...", "Hãy click trong game...", "Clique no jogo...")
K("ex.humanize", "Variar el ritmo", "Vary the rhythm", "Thay đổi nhịp", "Variar o ritmo")
K("ex.humanize_d", "Intervalos algo irregulares", "Slightly irregular intervals", "Khoảng cách hơi không đều", "Intervalos um pouco irregulares")
K("ex.pauseui", "Pausar sobre la ventana", "Pause over the window", "Tạm dừng trên cửa sổ", "Pausar sobre a janela")
K("ex.pauseui_d", "No hace clic encima de MultiLoader", "Does not click on top of MultiLoader", "Không click lên MultiLoader", "Não clica em cima do MultiLoader")
K("ex.sec_afk", "ANTI-AFK ACTIVO", "ACTIVE ANTI-AFK", "CHỐNG AFK CHỦ ĐỘNG", "ANTI-AFK ATIVO")
K("ex.afk", "Acción periódica", "Periodic action", "Hành động định kỳ", "Ação periódica")
K("ex.afk_d", "Actúa aunque el juego no avise de inactividad", "Acts even if the game gives no idle warning", "Hoạt động dù game không cảnh báo", "Age mesmo sem aviso de inatividade")
K("ex.afk_every", "Cada (segundos)", "Every (seconds)", "Mỗi (giây)", "A cada (segundos)")
K("ex.afk_every_d", "Tiempo entre acciones", "Time between actions", "Thời gian giữa các hành động", "Tempo entre ações")
K("ex.afk_jump", "Saltar también", "Also jump", "Nhảy cả", "Pular também")
K("ex.afk_jump_d", "El personaje salta en cada acción", "The character jumps on each action", "Nhân vật nhảy mỗi lần", "O personagem pula a cada ação")
K("ex.sec_cross", "MIRA", "CROSSHAIR", "TÂM NGẮM", "MIRA")
K("ex.cross", "Mira personalizada", "Custom crosshair", "Tâm ngắm tùy chỉnh", "Mira personalizada")
K("ex.cross_d", "Dibuja una mira en el centro de la pantalla", "Draws a crosshair at the center of the screen", "Vẽ tâm ngắm ở giữa màn hình", "Desenha uma mira no centro da tela")
K("ex.style", "Estilo", "Style", "Kiểu", "Estilo")
K("ex.style_d", "Forma de la mira", "Crosshair shape", "Hình dạng tâm", "Forma da mira")
K("cx.s_cross", "Cruz", "Cross", "Chữ thập", "Cruz")
K("cx.s_crossdot", "Cruz+punto", "Cross+dot", "Thập+chấm", "Cruz+ponto")
K("cx.s_dot", "Punto", "Dot", "Chấm", "Ponto")
K("cx.s_circle", "Círculo", "Circle", "Vòng", "Círculo")
K("cx.s_tshape", "T", "T", "Chữ T", "T")
K("ex.color", "Color", "Color", "Màu", "Cor")
K("ex.hex", "Código de color (#RRGGBB)", "Color code (#RRGGBB)", "Mã màu (#RRGGBB)", "Código de cor (#RRGGBB)")
K("ex.size", "Tamaño", "Size", "Kích thước", "Tamanho")
K("ex.size_d", "Largo de cada línea", "Length of each line", "Độ dài mỗi nét", "Comprimento de cada linha")
K("ex.thick", "Grosor", "Thickness", "Độ dày", "Espessura")
K("ex.thick_d", "Ancho de las líneas", "Line width", "Độ rộng nét", "Largura das linhas")
K("ex.gap", "Separación", "Gap", "Khoảng trống", "Espaço")
K("ex.gap_d", "Espacio libre en el centro", "Free space at the center", "Khoảng trống ở giữa", "Espaço livre no centro")
K("ex.dot", "Punto central", "Center dot", "Chấm giữa", "Ponto central")
K("ex.dot_d", "Tamaño del punto", "Dot size", "Kích thước chấm", "Tamanho do ponto")
K("ex.opacity", "Opacidad (%)", "Opacity (%)", "Độ đục (%)", "Opacidade (%)")
K("ex.opacity_d", "Qué tan visible es", "How visible it is", "Mức độ hiển thị", "Quão visível é")
K("ex.outline", "Contorno negro", "Black outline", "Viền đen", "Contorno preto")
K("ex.outline_d", "Se ve mejor sobre cualquier fondo", "Easier to see on any background", "Dễ thấy trên mọi nền", "Mais fácil de ver em qualquer fundo")
K("ex.ox", "Desplazar horizontal", "Shift horizontally", "Dịch ngang", "Deslocar horizontal")
K("ex.ox_d", "Píxeles a izquierda (-) o derecha (+)", "Pixels left (-) or right (+)", "Điểm ảnh sang trái (-) hoặc phải (+)", "Pixels à esquerda (-) ou direita (+)")
K("ex.oy", "Desplazar vertical", "Shift vertically", "Dịch dọc", "Deslocar vertical")
K("ex.oy_d", "Píxeles hacia arriba (-) o abajo (+)", "Pixels up (-) or down (+)", "Điểm ảnh lên (-) hoặc xuống (+)", "Pixels para cima (-) ou baixo (+)")
K("ex.locked", "Solo con el mouse bloqueado", "Only with the mouse locked", "Chỉ khi chuột bị khóa", "Só com o mouse travado")
K("ex.locked_d", "Se oculta en menús y pantallas", "Hidden in menus and screens", "Ẩn trong menu và màn hình", "Oculta em menus e telas")
K("ex.hidecur", "Ocultar cursor del juego", "Hide the game cursor", "Ẩn con trỏ của game", "Ocultar o cursor do jogo")
K("ex.hidecur_d", "Útil si el juego dibuja su propia mira", "Useful if the game draws its own crosshair", "Hữu ích nếu game tự vẽ tâm", "Útil se o jogo desenha a própria mira")
K("ck.on", "Autoclicker activado: %d CPS", "Autoclicker on: %d CPS", "Đã bật tự động click: %d CPS", "Autoclicker ligado: %d CPS")
K("ck.off", "Autoclicker desactivado", "Autoclicker off", "Đã tắt tự động click", "Autoclicker desligado")
K("ck.key_set", "Tecla del autoclicker: %s", "Autoclicker hotkey: %s", "Phím tự động click: %s", "Tecla do autoclicker: %s")
K("ck.pt_set", "Punto fijo guardado: %d, %d", "Fixed point saved: %d, %d", "Đã lưu điểm cố định: %d, %d", "Ponto fixo salvo: %d, %d")
K("ck.no_input", "Este executor no permite simular clics", "This executor cannot simulate clicks", "Executor này không thể giả lập click", "Este executor não permite simular cliques")
K("ex.trigger", "Modo", "Mode", "Chế độ", "Modo")
K("ex.trigger_d", "Alternar con la tecla o mantenerla pulsada", "Toggle with the key or hold it down", "Bật/tắt bằng phím hoặc giữ phím", "Alternar com a tecla ou mantê-la pressionada")
K("ex.t_toggle", "Alternar", "Toggle", "Bật/tắt", "Alternar")
K("ex.t_hold", "Mantener", "Hold", "Giữ phím", "Manter")
K("ex.stop", "Detener tras (min)", "Stop after (min)", "Dừng sau (phút)", "Parar após (min)")
K("ex.stop_d", "0 = no se detiene solo", "0 = never stops by itself", "0 = không tự dừng", "0 = não para sozinho")
K("ex.sec_key", "TECLA AUTOMÁTICA", "AUTO KEY", "PHÍM TỰ ĐỘNG", "TECLA AUTOMÁTICA")
K("ex.ak", "Pulsar tecla sola", "Auto key press", "Tự nhấn phím", "Pressionar tecla sozinho")
K("ex.ak_d", "Repite una tecla (ej. E para recoger o interactuar)", "Repeats a key (e.g. E to collect or interact)", "Lặp lại một phím (vd. E để nhặt hoặc tương tác)", "Repete uma tecla (ex.: E para coletar ou interagir)")
K("ex.ak_key", "Tecla a pulsar", "Key to press", "Phím cần nhấn", "Tecla a pressionar")
K("ex.ak_key_d", "La que se repite", "The one that repeats", "Phím được lặp lại", "A que se repete")
K("ex.ak_tog", "Tecla de activación", "Toggle hotkey", "Phím bật/tắt", "Tecla de ativação")
K("ex.ak_tog_d", "Activa y desactiva la repetición", "Turns the repetition on and off", "Bật và tắt việc lặp", "Liga e desliga a repetição")
K("ex.ak_ms", "Cada (ms)", "Every (ms)", "Mỗi (ms)", "A cada (ms)")
K("ex.ak_ms_d", "Tiempo entre pulsaciones", "Time between presses", "Thời gian giữa các lần nhấn", "Tempo entre pressionamentos")
K("ex.sec_cam", "CÁMARA", "CAMERA", "CAMERA", "CÂMERA")
K("ex.fov", "Campo de visión", "Field of view", "Góc nhìn", "Campo de visão")
K("ex.fov_d", "Mantiene el FOV que elijas", "Keeps the FOV you choose", "Giữ FOV bạn chọn", "Mantém o FOV escolhido")
K("ex.fov_v", "Valor de FOV", "FOV value", "Giá trị FOV", "Valor do FOV")
K("ex.fov_v_d", "De 30 a 120", "From 30 to 120", "Từ 30 đến 120", "De 30 a 120")
K("ex.sec_hud", "ESTADO EN PANTALLA", "ON-SCREEN STATUS", "TRẠNG THÁI TRÊN MÀN HÌNH", "ESTADO NA TELA")
K("ex.hud", "HUD de estado", "Status HUD", "HUD trạng thái", "HUD de estado")
K("ex.hud_d", "FPS, ping, memoria y tiempo en una esquina", "FPS, ping, memory and time in a corner", "FPS, ping, bộ nhớ và thời gian ở góc", "FPS, ping, memória e tempo em um canto")
K("ex.hud_c", "Esquina", "Corner", "Góc", "Canto")
K("ex.hud_c_d", "Dónde se muestra", "Where it is shown", "Nơi hiển thị", "Onde é mostrado")
K("ex.c_tl", "Arriba izq.", "Top left", "Trên trái", "Sup. esq.")
K("ex.c_tr", "Arriba der.", "Top right", "Trên phải", "Sup. dir.")
K("ex.c_bl", "Abajo izq.", "Bottom left", "Dưới trái", "Inf. esq.")
K("ex.c_br", "Abajo der.", "Bottom right", "Dưới phải", "Inf. dir.")
K("ex.hud_o", "Opacidad (%)", "Opacity (%)", "Độ đục (%)", "Opacidade (%)")
K("ex.hud_o_d", "Fondo del HUD", "HUD background", "Nền của HUD", "Fundo do HUD")
K("ex.style2", "Más estilos", "More styles", "Thêm kiểu", "Mais estilos")
K("ex.style2_d", "Otras formas de mira", "Other crosshair shapes", "Các hình dạng khác", "Outras formas de mira")
K("cx.s_x", "X", "X", "X", "X")
K("cx.s_square", "Cuadro", "Square", "Ô vuông", "Quadrado")
K("ex.pulse", "Pulso al hacer clic", "Pulse on click", "Nhấp nháy khi click", "Pulso ao clicar")
K("ex.pulse_d", "La mira crece un instante al disparar", "The crosshair grows briefly when you fire", "Tâm ngắm phóng to chốc lát khi bắn", "A mira cresce por um instante ao atirar")
K("ak.on", "Tecla automática activada: %s cada %d ms", "Auto key on: %s every %d ms", "Đã bật tự động nhấn phím: %s mỗi %d ms", "Tecla automática ligada: %s a cada %d ms")
K("ak.off", "Tecla automática desactivada", "Auto key off", "Đã tắt tự động nhấn phím", "Tecla automática desligada")
K("ex.m_seq", "Secuencia", "Sequence", "Chuỗi", "Sequência")
K("ex.pts", "Secuencia de puntos", "Point sequence", "Chuỗi điểm", "Sequência de pontos")
K("ex.pts_d", "%d puntos guardados (máx. 8)", "%d points saved (max. 8)", "Đã lưu %d điểm (tối đa 8)", "%d pontos salvos (máx. 8)")
K("ex.pts_add", "Añadir", "Add", "Thêm", "Adicionar")
K("ex.pts_c", "Borrar puntos", "Clear points", "Xóa điểm", "Limpar pontos")
K("ex.pts_c_d", "Vacía la secuencia de puntos", "Empties the point sequence", "Xóa chuỗi điểm", "Esvazia a sequência de pontos")
K("ex.pts_c_btn", "Borrar", "Clear", "Xóa", "Limpar")
K("ck.pt_add", "Punto %d añadido: %d, %d", "Point %d added: %d, %d", "Đã thêm điểm %d: %d, %d", "Ponto %d adicionado: %d, %d")
K("ex.sec_win", "VENTANA", "WINDOW", "CỬA SỔ", "JANELA")
K("ex.uikey", "Tecla para mostrar u ocultar", "Show/hide hotkey", "Phím hiện/ẩn", "Tecla para mostrar/ocultar")
K("ex.uikey_d", "Abre o esconde la ventana de MultiLoader", "Opens or hides the MultiLoader window", "Mở hoặc ẩn cửa sổ MultiLoader", "Abre ou esconde a janela do MultiLoader")
K("ex.sec_goal", "META DE MONEDAS", "CURRENCY GOAL", "MỤC TIÊU TIỀN TỆ", "META DE MOEDAS")
K("ex.goal", "Avisar al llegar a la meta", "Alert when the goal is reached", "Báo khi đạt mục tiêu", "Avisar ao atingir a meta")
K("ex.goal_d", "Envía un aviso por webhook cuando la moneda llega al valor", "Sends a webhook alert when the currency reaches the value", "Gửi thông báo webhook khi tiền tệ đạt giá trị", "Envia um aviso por webhook quando a moeda atinge o valor")
K("ex.goal_c", "Moneda", "Currency", "Tiền tệ", "Moeda")
K("ex.goal_c_ph", "Nombre de la moneda (ver pestaña Monedas)", "Currency name (see the Currencies tab)", "Tên tiền tệ (xem tab Tiền tệ)", "Nome da moeda (veja a aba Moedas)")
K("ex.goal_t", "Meta", "Goal", "Mục tiêu", "Meta")
K("ex.goal_t_ph", "Ej: 1000000 o 5m", "e.g. 1000000 or 5m", "VD: 1000000 hoặc 5m", "Ex: 1000000 ou 5m")
K("ex.goal_s", "Detener clics y teclas", "Stop clicks and keys", "Dừng click và phím", "Parar cliques e teclas")
K("ex.goal_s_d", "Al llegar apaga el autoclicker y la tecla automática", "On reaching it, turns off the autoclicker and auto key", "Khi đạt sẽ tắt tự động click và phím", "Ao atingir, desliga o autoclicker e a tecla automática")
K("gl.hit", "Meta alcanzada: %s llegó a %s (meta %s)", "Goal reached: %s hit %s (goal %s)", "Đạt mục tiêu: %s đạt %s (mục tiêu %s)", "Meta atingida: %s chegou a %s (meta %s)")
K("set.freeze_f", "FPS de congelamiento", "Freeze FPS", "FPS khi treo", "FPS de travamento")
K("set.freeze_f_d", "Se considera congelado con este FPS o menos", "Counts as frozen at this FPS or lower", "Coi là treo khi FPS bằng hoặc thấp hơn", "Considera travado com este FPS ou menos")
K("set.freeze_mem", "Memoria máxima (MB)", "Maximum memory (MB)", "Bộ nhớ tối đa (MB)", "Memória máxima (MB)")
K("set.freeze_mem_d", "0 = apagado; reconecta si se supera durante 1 min", "0 = off; reconnects if exceeded for 1 min", "0 = tắt; kết nối lại nếu vượt quá 1 phút", "0 = desligado; reconecta se exceder por 1 min")
K("set.fuse_h", "Pausa del fusible (h)", "Fuse pause (h)", "Thời gian nghỉ của cầu chì (giờ)", "Pausa do fusível (h)")
K("set.fuse_h_d", "Tiempo antes de reintentar un script con fusible", "Time before retrying a fused script", "Thời gian trước khi thử lại script bị ngắt", "Tempo antes de tentar de novo um script com fusível")
K("set.hook_fail", "Avisar de fallos", "Alert on failures", "Báo khi script lỗi", "Avisar de falhas")
K("set.hook_fail_d", "Cuando un script falla", "When a script fails", "Khi một script bị lỗi", "Quando um script falha")
K("set.hook_limit", "Avisar de límites", "Alert on limits", "Báo khi chạm giới hạn", "Avisar de limites")
K("set.hook_limit_d", "Rejoin, vigilante, fusible y congelamiento", "Rejoin, watcher, fuse and freeze", "Rejoin, giám sát, cầu chì và treo", "Rejoin, vigia, fusível e travamento")
K("set.hook_dc", "Avisar de desconexiones", "Alert on disconnections", "Báo khi mất kết nối", "Avisar de desconexões")
K("set.hook_dc_d", "Cuando la cuenta pierde la conexión", "When the account loses connection", "Khi tài khoản mất kết nối", "Quando a conta perde a conexão")
K("ex.sec_move", "MOVIMIENTO", "MOVEMENT", "DI CHUYỂN", "MOVIMENTO")
K("ex.speed", "Velocidad", "Speed", "Tốc độ", "Velocidade")
K("ex.speed_d", "Cambia la velocidad al caminar", "Changes your walking speed", "Thay đổi tốc độ đi bộ", "Muda a velocidade ao andar")
K("ex.speed_v", "Valor de velocidad", "Speed value", "Giá trị tốc độ", "Valor da velocidade")
K("ex.speed_v_d", "Lo normal es 16", "The default is 16", "Mặc định là 16", "O normal é 16")
K("ex.jump", "Salto", "Jump", "Nhảy", "Pulo")
K("ex.jump_d", "Cambia la fuerza del salto", "Changes your jump strength", "Thay đổi lực nhảy", "Muda a força do pulo")
K("ex.jump_v", "Valor de salto", "Jump value", "Giá trị nhảy", "Valor do pulo")
K("ex.jump_v_d", "Lo normal es 50", "The default is 50", "Mặc định là 50", "O normal é 50")
K("ex.zoom", "Zoom sin límite", "Unlimited zoom", "Zoom không giới hạn", "Zoom sem limite")
K("ex.zoom_d", "Quita el límite para alejar la cámara", "Removes the camera zoom-out limit", "Bỏ giới hạn kéo xa camera", "Remove o limite para afastar a câmera")
K("ex.zoom_v", "Distancia máxima", "Maximum distance", "Khoảng cách tối đa", "Distância máxima")
K("ex.zoom_v_d", "En studs", "In studs", "Tính bằng stud", "Em studs")
K("ex.tp", "TP con clic derecho", "Right-click teleport", "Dịch chuyển bằng chuột phải", "TP com clique direito")
K("ex.tp_d", "Toca el clic derecho para ir al punto señalado", "Tap right-click to go to the pointed spot", "Chạm chuột phải để đến điểm chỉ", "Toque o clique direito para ir ao ponto indicado")
K("ex.tp_mode", "Modo del TP", "Teleport mode", "Chế độ dịch chuyển", "Modo do TP")
K("ex.tp_mode_d", "Cómo se activa", "How it is triggered", "Cách kích hoạt", "Como é ativado")
K("ex.tp_tap", "Toque", "Tap", "Chạm", "Toque")
K("ex.tp_ctrl", "Ctrl+clic", "Ctrl+click", "Ctrl+click", "Ctrl+clique")
K("ex.sec_pos", "POSICIÓN GUARDADA", "SAVED POSITION", "VỊ TRÍ ĐÃ LƯU", "POSIÇÃO SALVA")
K("ex.pos_save", "Guardar posición", "Save position", "Lưu vị trí", "Salvar posição")
K("ex.pos_go", "Volver a la posición", "Return to position", "Quay lại vị trí", "Voltar à posição")
K("ex.pos_none", "Sin posición guardada en este juego", "No position saved in this game", "Chưa lưu vị trí trong game này", "Sem posição salva neste jogo")
K("ex.pos_btn_save", "Guardar", "Save", "Lưu", "Salvar")
K("ex.pos_btn_go", "Ir", "Go", "Đi", "Ir")
K("ex.pos_back", "Volver al reaparecer", "Return on respawn", "Quay lại khi hồi sinh", "Voltar ao reaparecer")
K("ex.pos_back_d", "Tras morir vuelve al punto guardado", "After dying, goes back to the saved spot", "Sau khi chết sẽ quay lại điểm đã lưu", "Depois de morrer volta ao ponto salvo")
K("mv.saved", "Posición guardada para este juego", "Position saved for this game", "Đã lưu vị trí cho game này", "Posição salva para este jogo")
K("mv.went", "Teletransportado a la posición guardada", "Teleported to the saved position", "Đã dịch chuyển đến vị trí đã lưu", "Teletransportado para a posição salva")
K("mv.none", "No hay personaje o posición guardada", "No character or saved position", "Không có nhân vật hoặc vị trí đã lưu", "Sem personagem ou posição salva")
K("ex.only", "Solo en juegos activados", "Only in enabled games", "Chỉ trong game đã bật", "Só em jogos ativados")
K("ex.only_d", "El movimiento solo actúa donde tú lo actives", "Movement only works where you enable it", "Di chuyển chỉ hoạt động ở nơi bạn bật", "O movimento só age onde você ativar")
K("ex.here", "Activar en este juego", "Enable in this game", "Bật trong game này", "Ativar neste jogo")
K("ex.here_d", "Para el juego donde estás ahora", "For the game you are in right now", "Cho game bạn đang chơi", "Para o jogo em que você está agora")
K("mv.off", "Activa primero el movimiento en este juego (Extras > Movimiento)", "Enable movement in this game first (Extras > Movement)", "Hãy bật di chuyển trong game này trước (Tiện ích > Di chuyển)", "Ative primeiro o movimento neste jogo (Extras > Movimento)")
K("e.reason_dc", "desconexión", "disconnection", "mất kết nối", "desconexão")
K("e.reason_fail", "falló la ejecución de %s", "execution of %s failed", "việc chạy %s thất bại", "a execução de %s falhou")
K("e.reason_retry", "reintento tras fallo de teletransporte", "retry after teleport failure", "thử lại sau khi dịch chuyển thất bại", "nova tentativa após falha de teletransporte")
K("e.reason_manual", "manual", "manual", "thủ công", "manual")
K("e.conn_lost", "conexión con el servidor perdida", "connection to the server lost", "mất kết nối với máy chủ", "conexão com o servidor perdida")
K("e.no_msg", "sin mensaje", "no message", "không có thông báo", "sem mensagem")

-- Motor: explicación de errores
K("x.missing_fn", "falta la función '%s' en tu executor o el script está desactualizado", "the function '%s' is missing in your executor or the script is outdated", "executor của bạn thiếu hàm '%s' hoặc script đã cũ", "a função '%s' não existe no seu executor ou o script está desatualizado")
K("x.404", "el enlace ya no existe (404)", "the link no longer exists (404)", "liên kết không còn tồn tại (404)", "o link não existe mais (404)")
K("x.403", "acceso rechazado (%s): enlace privado, bloqueado o requiere key", "access denied (%s): private or blocked link, or it requires a key", "bị từ chối truy cập (%s): liên kết riêng tư, bị chặn hoặc cần key", "acesso negado (%s): link privado, bloqueado ou exige key")
K("x.429", "demasiadas solicitudes (429): espera un momento o cambia de red", "too many requests (429): wait a moment or change network", "quá nhiều yêu cầu (429): hãy chờ một lát hoặc đổi mạng", "muitas solicitações (429): aguarde um momento ou troque de rede")
K("x.5xx", "el servidor del script falló (%s)", "the script server failed (%s)", "máy chủ của script gặp lỗi (%s)", "o servidor do script falhou (%s)")
K("x.http", "respuesta HTTP %s", "HTTP response %s", "phản hồi HTTP %s", "resposta HTTP %s")
K("x.slow", "la conexión tardó demasiado", "the connection took too long", "kết nối quá chậm", "a conexão demorou demais")
K("x.loop", "el script se quedó en un bucle sin pausas y Roblox lo detuvo", "the script got stuck in a loop without pauses and Roblox stopped it", "script bị kẹt trong vòng lặp không nghỉ và Roblox đã dừng nó", "o script travou em um loop sem pausas e o Roblox o interrompeu")
K("x.nilidx", "el script usó algo que aún no existe (personaje, GUI o dato del juego)", "the script used something that does not exist yet (character, GUI or game data)", "script dùng thứ chưa tồn tại (nhân vật, GUI hoặc dữ liệu game)", "o script usou algo que ainda não existe (personagem, GUI ou dado do jogo)")
K("x.stack", "recursión excesiva: el script chocó con otro o está roto", "excessive recursion: the script clashed with another one or is broken", "đệ quy quá mức: script xung đột với script khác hoặc bị hỏng", "recursão excessiva: o script colidiu com outro ou está quebrado")
K("x.data", "datos inesperados: el juego pudo actualizarse y el script quedó desactualizado", "unexpected data: the game may have updated and the script is outdated", "dữ liệu bất ngờ: game có thể đã cập nhật và script đã cũ", "dados inesperados: o jogo pode ter atualizado e o script ficou desatualizado")
K("x.perm", "tu executor no tiene permisos suficientes para esa acción", "your executor lacks the permissions for that action", "executor của bạn không đủ quyền cho thao tác đó", "o seu executor não tem permissões suficientes para essa ação")
K("x.key", "el script rechazó la key", "the script rejected the key", "script đã từ chối key", "o script rejeitou a key")
K("x.httpblock", "las solicitudes HTTP están bloqueadas", "HTTP requests are blocked", "các yêu cầu HTTP bị chặn", "as solicitações HTTP estão bloqueadas")
K("x.generic", "error interno del script (puede estar desactualizado o ser incompatible con tu executor)", "internal script error (it may be outdated or incompatible with your executor)", "lỗi nội bộ của script (có thể đã cũ hoặc không tương thích với executor)", "erro interno do script (pode estar desatualizado ou incompatível com o seu executor)")
K("x.empty", "respuesta vacía o página de error", "empty response or error page", "phản hồi trống hoặc trang lỗi", "resposta vazia ou página de erro")

-- Registro de teletransportes
K("tp.rj_same", "Rejoin al mismo servidor", "Rejoin to the same server", "Rejoin vào cùng máy chủ", "Rejoin no mesmo servidor")
K("tp.rj_new", "Rejoin a un servidor nuevo", "Rejoin to a new server", "Rejoin vào máy chủ mới", "Rejoin em servidor novo")
K("tp.rj_fail", "Rejoin falló: %s", "Rejoin failed: %s", "Rejoin thất bại: %s", "Rejoin falhou: %s")
K("tp.rj_limit", "Rejoin detenido: límite de intentos", "Rejoin stopped: attempt limit", "Đã dừng rejoin: hết số lần thử", "Rejoin parado: limite de tentativas")
K("tp.rj_sched", "Rejoin programado: %s", "Rejoin scheduled: %s", "Đã lên lịch rejoin: %s", "Rejoin agendado: %s")
K("tp.rj_cancel", "Rejoin cancelado", "Rejoin cancelled", "Đã hủy rejoin", "Rejoin cancelado")
K("tp.dc", "Desconexión: %s", "Disconnection: %s", "Mất kết nối: %s", "Desconexão: %s")
K("tp.detected", "Teletransporte detectado", "Teleport detected", "Phát hiện dịch chuyển", "Teletransporte detectado")
K("tp.failed", "Teletransporte falló: %s", "Teleport failed: %s", "Dịch chuyển thất bại: %s", "Teletransporte falhou: %s")
K("tp.session", "Sesión en %s (servidor %s)", "Session in %s (server %s)", "Phiên tại %s (máy chủ %s)", "Sessão em %s (servidor %s)")

-- Estados
K("st.err", "Con errores (%d)", "With errors (%d)", "Có lỗi (%d)", "Com erros (%d)")
K("st.run", "Cargando...", "Loading...", "Đang tải...", "Carregando...")
K("st.ok", "Funcionando", "Running", "Đang hoạt động", "Funcionando")
K("st.wait", "En espera", "Idle", "Đang chờ", "Em espera")
K("ss.ok", "activo", "active", "hoạt động", "ativo")
K("ss.run", "cargando", "loading", "đang tải", "carregando")
K("ss.fail", "error", "error", "lỗi", "erro")
K("ss.pend", "pendiente", "pending", "chờ", "pendente")
K("ss.global", "global", "global", "chung", "global")

-- Inicio
K("home.id_age", "ID %s  -  %s días de cuenta", "ID %s  -  account age %s days", "ID %s  -  tài khoản %s ngày", "ID %s  -  conta com %s dias")
K("home.show", "Mostrar", "Show", "Hiện", "Mostrar")
K("home.hide", "Censurar", "Hide", "Che tên", "Ocultar")
K("home.link", "Vincular", "Link", "Liên kết", "Vincular")
K("home.scripts", "SCRIPTS EN EJECUCIÓN", "RUNNING SCRIPTS", "SCRIPT ĐANG CHẠY", "SCRIPTS EM EXECUÇÃO")
K("home.counts", "propios %d/%d  globales %d/%d", "own %d/%d  global %d/%d", "riêng %d/%d  chung %d/%d", "próprios %d/%d  globais %d/%d")
K("home.noscripts", "Sin scripts para este lugar. Vincúlalo en la pestaña Scripts.", "No scripts for this place. Link it in the Scripts tab.", "Chưa có script cho nơi này. Hãy liên kết trong tab Script.", "Sem scripts para este lugar. Vincule na aba Scripts.")
K("home.tp", "TELETRANSPORTE AUTOMÁTICO", "AUTO TELEPORT", "DỊCH CHUYỂN TỰ ĐỘNG", "TELETRANSPORTE AUTOMÁTICO")
K("home.tpline", "Rejoin %s  -  intentos %d/%d  -  persistir %s", "Rejoin %s  -  attempts %d/%d  -  persist %s", "Rejoin %s  -  lần thử %d/%d  -  duy trì %s", "Rejoin %s  -  tentativas %d/%d  -  persistir %s")
K("home.noevents", "Sin eventos todavía", "No events yet", "Chưa có sự kiện", "Nenhum evento ainda")
K("home.log", "REGISTRO", "LOG", "NHẬT KÝ", "REGISTRO")
K("home.stats", "ESTADÍSTICAS DE EJECUCIÓN", "RUN STATISTICS", "THỐNG KÊ CHẠY", "ESTATÍSTICAS DE EXECUÇÃO")
K("home.st1", "Ejecuciones: %d  (OK %d / Err %d)", "Runs: %d  (OK %d / Err %d)", "Lượt chạy: %d  (OK %d / Lỗi %d)", "Execuções: %d  (OK %d / Err %d)")
K("home.st2", "Reintentos: %d   Rejoins: %d", "Retries: %d   Rejoins: %d", "Thử lại: %d   Rejoin: %d", "Novas tentativas: %d   Rejoins: %d")
K("home.st3", "Sesión: %s", "Session: %s", "Phiên: %s", "Sessão: %s")
K("home.place", "Place %s  -  %d/%d jugadores", "Place %s  -  %d/%d players", "Place %s  -  %d/%d người chơi", "Place %s  -  %d/%d jogadores")
K("home.profile", "Perfil: %s", "Profile: %s", "Hồ sơ: %s", "Perfil: %s")
K("home.noprofile", "sin perfil vinculado", "no linked profile", "chưa liên kết hồ sơ", "sem perfil vinculado")
K("home.byuni", "(por universo)", "(by universe)", "(theo universe)", "(por universo)")
K("home.server", "Servidor %s", "Server %s", "Máy chủ %s", "Servidor %s")
K("home.local", "local", "local", "cục bộ", "local")

-- Mensajes de la interfaz
K("u.link_hint", [[Selecciona el perfil y pulsa "Vincular aquí"]], [[Select the profile and press "Link here"]], [[Chọn hồ sơ rồi nhấn "Liên kết tại đây"]], [[Selecione o perfil e toque em "Vincular aqui"]])
K("u.game_created", "Juego creado. Cambia el ID y pulsa Aplicar", "Game created. Change the ID and press Apply", "Đã tạo game. Đổi ID rồi nhấn Áp dụng", "Jogo criado. Altere o ID e toque em Aplicar")
K("u.game_added", "Juego actual agregado: %s", "Current game added: %s", "Đã thêm game hiện tại: %s", "Jogo atual adicionado: %s")
K("u.global_info", "Los scripts globales se ejecutan en cualquier juego", "Global scripts run in any game", "Script chung chạy ở mọi game", "Scripts globais executam em qualquer jogo")
K("u.need_game", "Selecciona un juego primero", "Select a game first", "Hãy chọn một game trước", "Selecione um jogo primeiro")
K("u.need_id", "Escribe al menos un ID", "Enter at least one ID", "Nhập ít nhất một ID", "Digite pelo menos um ID")
K("u.bad_ids", "Los IDs deben ser solo números, separados por coma", "IDs must be numbers only, separated by commas", "ID chỉ được là số, cách nhau bằng dấu phẩy", "Os IDs devem ser apenas números, separados por vírgula")
K("u.id_exists", "Ya existe un juego con ese ID", "A game with that ID already exists", "Đã có game với ID này", "Já existe um jogo com esse ID")
K("u.game_updated", "Juego actualizado", "Game updated", "Đã cập nhật game", "Jogo atualizado")
K("u.link_select", "Selecciona primero el juego al que quieres vincular este lugar", "First select the game you want to link this place to", "Hãy chọn game bạn muốn liên kết với place này", "Selecione primeiro o jogo ao qual deseja vincular este lugar")
K("u.link_own", "Este lugar ya existe como un juego propio (%s)", "This place already exists as its own game (%s)", "Place này đã tồn tại như một game riêng (%s)", "Este lugar já existe como um jogo próprio (%s)")
K("u.link_other", "Este lugar ya está vinculado a %s", "This place is already linked to %s", "Place này đã được liên kết với %s", "Este lugar já está vinculado a %s")
K("u.link_ok", "Lugar %s vinculado a %s. Pulsa Ejecutar juego", "Place %s linked to %s. Press Run game", "Đã liên kết place %s với %s. Nhấn Chạy game", "Lugar %s vinculado a %s. Toque em Executar jogo")
K("u.game_deleted", "Juego eliminado", "Game deleted", "Đã xóa game", "Jogo excluído")
K("u.need_game2", "Selecciona o crea un juego primero", "Select or create a game first", "Hãy chọn hoặc tạo một game trước", "Selecione ou crie um jogo primeiro")
K("u.name_url", "Falta el nombre o la URL", "Name or URL missing", "Thiếu tên hoặc URL", "Falta o nome ou a URL")
K("u.bad_url", "Usa una URL http(s) o un archivo que exista en la carpeta workspace", "Use an http(s) URL or a file that exists in the workspace folder", "Dùng URL http(s) hoặc tệp có trong thư mục workspace", "Use uma URL http(s) ou um arquivo que exista na pasta workspace")
K("u.dup_name", "Ya existe un script con ese nombre en este juego", "A script with that name already exists in this game", "Đã có script cùng tên trong game này", "Já existe um script com esse nome neste jogo")
K("u.script_updated", "Script actualizado", "Script updated", "Đã cập nhật script", "Script atualizado")
K("u.script_added", "Script agregado", "Script added", "Đã thêm script", "Script adicionado")
K("u.pick_script", "Selecciona un script de la lista para probarlo", "Select a script from the list to test it", "Chọn một script trong danh sách để thử", "Selecione um script da lista para testá-lo")
K("u.script_deleted", "Script eliminado", "Script deleted", "Đã xóa script", "Script excluído")
K("u.need_game3", "Selecciona un juego en la pestaña Scripts primero", "Select a game in the Scripts tab first", "Hãy chọn một game trong tab Script trước", "Selecione um jogo na aba Scripts primeiro")
K("u.not_current", "Este no es el juego actual (%s), puede no funcionar", "This is not the current game (%s), it may not work", "Đây không phải game hiện tại (%s), có thể không chạy", "Este não é o jogo atual (%s), pode não funcionar")
K("u.minimized", "Ventana minimizada (toca el botón flotante o %s para abrirla)", "Window minimized (tap the floating button or %s to open it)", "Đã thu nhỏ cửa sổ (chạm nút nổi hoặc %s để mở)", "Janela minimizada (toque no botão flutuante ou %s para abrir)")
K("u.autorun", "Autoejecutando %d script(s) para el juego %s", "Auto-running %d script(s) for game %s", "Đang tự chạy %d script cho game %s", "Autoexecutando %d script(s) para o jogo %s")
K("u.unlinked", [[Este lugar (%s) no está vinculado a ningún juego. En Scripts, selecciona el perfil y pulsa "Vincular aquí"]], [[This place (%s) is not linked to any game. In Scripts, select the profile and press "Link here"]], [[Place này (%s) chưa được liên kết với game nào. Trong tab Script, chọn hồ sơ rồi nhấn "Liên kết tại đây"]], [[Este lugar (%s) não está vinculado a nenhum jogo. Em Scripts, selecione o perfil e toque em "Vincular aqui"]])
K("u.autorun_off", "La autoejecución está desactivada", "Auto-run is turned off", "Tự chạy đang tắt", "A autoexecução está desativada")
K("u.learned", "Universo %s recordado para el perfil %s", "Universe %s remembered for profile %s", "Đã ghi nhớ universe %s cho hồ sơ %s", "Universo %s memorizado para o perfil %s")

K("home.detecting", "detectando...", "detecting...", "đang nhận diện...", "detectando...")
K("u.detecting", "Detectando a qué juego pertenece este lugar...", "Detecting which game this place belongs to...", "Đang xác định place này thuộc game nào...", "Detectando a qual jogo este lugar pertence...")
K("u.matched_uni", "Perfil %s detectado por universo", "Profile %s detected by universe", "Đã nhận diện hồ sơ %s theo universe", "Perfil %s detectado por universo")

-- Scripts
K("sc.link", "Vincular aquí", "Link here", "Liên kết tại đây", "Vincular aqui")
K("sc.new_game", "+ Juego", "+ Game", "+ Game", "+ Jogo")
K("sc.this", "+ Actual", "+ Current", "+ Hiện tại", "+ Atual")
K("sc.global", "+ Global (todos)", "+ Global (all)", "+ Chung (tất cả)", "+ Global (todos)")
K("sc.ids_ph", "IDs del juego (separados por coma)", "Game IDs (comma separated)", "ID game (cách nhau bằng dấu phẩy)", "IDs do jogo (separados por vírgula)")
K("sc.name_ph", "Nombre del juego", "Game name", "Tên game", "Nome do jogo")
K("sc.apply", "Aplicar", "Apply", "Áp dụng", "Aplicar")
K("sc.script_name", "Nombre del script", "Script name", "Tên script", "Nome do script")
K("sc.url_ph", "URL (raw) o archivo del workspace (ej: mi_script.lua)", "URL (raw) or workspace file (e.g. my_script.lua)", "URL (raw) hoặc tệp workspace (vd: my_script.lua)", "URL (raw) ou arquivo do workspace (ex: meu_script.lua)")
K("sc.pre_ph", [[Código previo opcional (ej: getgenv().script_key = "...")]], [[Optional pre-code (e.g. getgenv().script_key = "...")]], [[Mã tiền xử lý tùy chọn (vd: getgenv().script_key = "...")]], [[Código prévio opcional (ex: getgenv().script_key = "...")]])
K("sc.delay_ph", "Espera (s)", "Delay (s)", "Chờ (giây)", "Espera (s)")
K("sc.verify", "Verificar interfaz", "Verify interface", "Kiểm tra giao diện", "Verificar interface")
K("sc.watch", "Vigilar", "Watch", "Giám sát", "Vigiar")
K("sc.rejoin", "Rejoin si falla", "Rejoin on fail", "Rejoin khi lỗi", "Rejoin se falhar")
K("sc.save", "Guardar", "Save", "Lưu", "Salvar")
K("sc.new", "Nuevo", "New", "Mới", "Novo")
K("sc.test", "Probar", "Test", "Thử", "Testar")
K("sc.delete", "Eliminar", "Delete", "Xóa", "Excluir")
K("sc.tag_watch", "[vigilar]", "[watch]", "[giám sát]", "[vigiar]")
K("sc.tag_rejoin", "[rejoin]", "[rejoin]", "[rejoin]", "[rejoin]")
K("sc.all_games", "Todos los juegos", "All games", "Tất cả game", "Todos os jogos")
K("sc.new_name", "Juego nuevo", "New game", "Game mới", "Jogo novo")
K("sc.game_n", "Juego %s", "Game %s", "Game %s", "Jogo %s")

-- Interfaz general
K("ui.sure", "¿Seguro?", "Sure?", "Chắc chứ?", "Certeza?")
K("ui.ready", "Listo", "Ready", "Sẵn sàng", "Pronto")
K("ui.cancel", "Cancelar", "Cancel", "Hủy", "Cancelar")
K("ui.run", "Ejecutar juego", "Run game", "Chạy game", "Executar jogo")
K("tab.home", "Inicio", "Home", "Trang chủ", "Início")
K("tab.scripts", "Scripts", "Scripts", "Script", "Scripts")
K("tab.perf", "Rendimiento", "Performance", "Hiệu năng", "Desempenho")
K("tab.settings", "Ajustes", "Settings", "Cài đặt", "Ajustes")
K("th.glass", "Cristal", "Glass", "Kính", "Cristal")
K("th.dark", "Oscuro", "Dark", "Tối", "Escuro")
K("th.logo", "Logo", "Logo", "Logo", "Logo")

-- Ajustes
K("set.sec_look", "APARIENCIA", "APPEARANCE", "GIAO DIỆN", "APARÊNCIA")
K("set.theme", "Tema", "Theme", "Chủ đề", "Tema")
K("set.instant", "Se aplica al instante", "Applies instantly", "Áp dụng ngay", "Aplica na hora")
K("set.blur", "Desenfoque de fondo", "Background blur", "Làm mờ nền", "Desfoque de fundo")
K("set.blur_d", "Efecto cristal: desenfoca el juego mientras la ventana está abierta", "Glass effect: blurs the game while the window is open", "Hiệu ứng kính: làm mờ game khi cửa sổ đang mở", "Efeito cristal: desfoca o jogo enquanto a janela está aberta")
K("set.minimize", "Minimizar al terminar de cargar", "Minimize when loading finishes", "Thu nhỏ khi tải xong", "Minimizar ao terminar de carregar")
K("set.minimize_d", "Oculta la ventana cuando los scripts inician sin errores", "Hides the window when scripts start without errors", "Ẩn cửa sổ khi các script khởi động không lỗi", "Oculta a janela quando os scripts iniciam sem erros")
K("set.sec_lang", "IDIOMA", "LANGUAGE", "NGÔN NGỮ", "IDIOMA")
K("set.lang", "Idioma", "Language", "Ngôn ngữ", "Idioma")
K("set.sec_priv", "PRIVACIDAD", "PRIVACY", "QUYỀN RIÊNG TƯ", "PRIVACIDADE")
K("set.censor", "Censurar nombre", "Hide name", "Che tên", "Ocultar nome")
K("set.censor_d", "Oculta tu nombre en el inicio; toca el nombre para verlo unos segundos", "Hides your name on Home; tap the name to reveal it for a few seconds", "Ẩn tên ở trang chủ; chạm vào tên để xem vài giây", "Oculta seu nome no início; toque no nome para vê-lo por alguns segundos")
K("set.sec_auto", "AUTOEJECUCIÓN INTERNA", "INTERNAL AUTOEXEC", "TỰ CHẠY NỘI BỘ", "AUTOEXECUÇÃO INTERNA")
K("set.autorun", "Autoejecutar al entrar", "Auto-run on join", "Tự chạy khi vào game", "Autoexecutar ao entrar")
K("set.autorun_d", "Ejecuta los scripts globales y los del juego actual", "Runs the global scripts and the current game's scripts", "Chạy script chung và script của game hiện tại", "Executa os scripts globais e os do jogo atual")
K("set.persist", "Mantener tras teletransportes", "Keep after teleports", "Giữ sau khi dịch chuyển", "Manter após teletransportes")
K("set.persist_d", "Vuelve a cargar el loader con queue_on_teleport", "Reloads the loader with queue_on_teleport", "Tải lại loader bằng queue_on_teleport", "Recarrega o loader com queue_on_teleport")
K("set.waitchar", "Esperar al personaje", "Wait for character", "Chờ nhân vật", "Esperar o personagem")
K("set.waitchar_d", "Evita errores de scripts que necesitan al jugador cargado", "Avoids errors in scripts that need the player loaded", "Tránh lỗi ở script cần nhân vật đã tải", "Evita erros em scripts que precisam do jogador carregado")
K("set.cache", "Copia local de respaldo", "Local backup copy", "Bản sao lưu cục bộ", "Cópia local de reserva")
K("set.cache_d", "Usa la última versión que funcionó si el enlace cae", "Uses the last working version if the link goes down", "Dùng phiên bản chạy được gần nhất nếu liên kết hỏng", "Usa a última versão que funcionou se o link cair")
K("set.byuni", "Detectar por universo", "Detect by universe", "Nhận diện theo universe", "Detectar por universo")
K("set.byuni_d", "Todos los lugares del mismo juego usan el mismo perfil", "All places of the same game use the same profile", "Mọi place của cùng một game dùng chung hồ sơ", "Todos os lugares do mesmo jogo usam o mesmo perfil")
K("set.sec_compat", "COMPATIBILIDAD", "COMPATIBILITY", "TƯƠNG THÍCH", "COMPATIBILIDADE")
K("set.compat", "Adaptar scripts a tu executor", "Adapt scripts to your executor", "Điều chỉnh script cho executor", "Adaptar scripts ao seu executor")
K("set.compat_d", "Alias de funciones faltantes y aviso de incompatibilidades", "Aliases for missing functions and incompatibility warnings", "Tạo bí danh cho hàm thiếu và cảnh báo không tương thích", "Aliases para funções ausentes e aviso de incompatibilidades")
K("set.sec_rejoin", "REJOIN", "REJOIN", "REJOIN", "REJOIN")
K("set.rj_dc", "Rejoin al desconectarse", "Rejoin on disconnect", "Rejoin khi mất kết nối", "Rejoin ao desconectar")
K("set.rj_dc_d", "Detecta kicks, errores de conexión y pantallas de error", "Detects kicks, connection errors and error screens", "Phát hiện bị kick, lỗi kết nối và màn hình lỗi", "Detecta kicks, erros de conexão e telas de erro")
K("set.rj_fail", "Rejoin si falla la ejecución", "Rejoin if execution fails", "Rejoin khi chạy thất bại", "Rejoin se a execução falhar")
K("set.rj_fail_d", "Si un script no logra iniciar tras los reintentos", "If a script fails to start after the retries", "Nếu script không khởi động được sau các lần thử lại", "Se um script não iniciar após as novas tentativas")
K("set.rj_same", "Volver al mismo servidor", "Return to the same server", "Quay lại cùng máy chủ", "Voltar ao mesmo servidor")
K("set.rj_same_d", "Si no es posible, entra a uno nuevo", "If not possible, joins a new one", "Nếu không được, vào máy chủ mới", "Se não for possível, entra em um novo")
K("set.rj_delay", "Espera antes del rejoin", "Delay before rejoin", "Chờ trước khi rejoin", "Espera antes do rejoin")
K("set.rj_delay_d", "Segundos de cuenta atrás (puedes cancelar)", "Countdown seconds (you can cancel)", "Số giây đếm ngược (có thể hủy)", "Segundos de contagem regressiva (pode cancelar)")
K("set.rj_max", "Intentos máximos", "Max attempts", "Số lần thử tối đa", "Máximo de tentativas")
K("set.rj_max_d", "Dentro de una ventana de 10 minutos", "Within a 10 minute window", "Trong khoảng 10 phút", "Dentro de uma janela de 10 minutos")
K("set.sec_tools", "HERRAMIENTAS", "TOOLS", "CÔNG CỤ", "FERRAMENTAS")
K("set.sec_log", "REGISTRO", "LOG", "NHẬT KÝ", "REGISTRO")
K("tool.rejoin", "Rejoin ahora", "Rejoin now", "Rejoin ngay", "Rejoin agora")
K("tool.diag", "Diagnóstico", "Diagnostics", "Chẩn đoán", "Diagnóstico")
K("tool.copylog", "Copiar registro", "Copy log", "Sao chép nhật ký", "Copiar registro")
K("tool.export", "Exportar", "Export", "Xuất", "Exportar")
K("tool.import", "Importar", "Import", "Nhập", "Importar")
K("tool.resetstats", "Reiniciar stats", "Reset stats", "Đặt lại thống kê", "Zerar estatísticas")
K("tl.exec", "Executor: %s", "Executor: %s", "Executor: %s", "Executor: %s")
K("tl.supported", "Soportadas: %s", "Supported: %s", "Hỗ trợ: %s", "Suportadas: %s")
K("tl.none", "ninguna", "none", "không có", "nenhuma")
K("tl.missing", "Faltan: %s", "Missing: %s", "Thiếu: %s", "Faltam: %s")
K("tl.self", "Archivo del loader: %s", "Loader file: %s", "Tệp loader: %s", "Arquivo do loader: %s")
K("tl.self_none", "no encontrado (si lo tienes en autoexec no hace falta)", "not found (not needed if it is in autoexec)", "không tìm thấy (không cần nếu đã ở autoexec)", "não encontrado (não precisa se estiver no autoexec)")
K("tl.copied", "Registro copiado (%d líneas)", "Log copied (%d lines)", "Đã sao chép nhật ký (%d dòng)", "Registro copiado (%d linhas)")
K("tl.noclip", "Tu executor no permite copiar al portapapeles", "Your executor cannot copy to the clipboard", "Executor của bạn không thể sao chép vào clipboard", "O seu executor não permite copiar para a área de transferência")
K("tl.exp_both", "Exportado al portapapeles y a %s", "Exported to the clipboard and to %s", "Đã xuất vào clipboard và %s", "Exportado para a área de transferência e para %s")
K("tl.exp_clip", "Exportado al portapapeles", "Exported to the clipboard", "Đã xuất vào clipboard", "Exportado para a área de transferência")
K("tl.exp_file", "Exportado a %s", "Exported to %s", "Đã xuất ra %s", "Exportado para %s")
K("tl.exp_fail", "Tu executor no permite exportar", "Your executor cannot export", "Executor của bạn không thể xuất", "O seu executor não permite exportar")
K("tl.imp_nofile", "No existe %s en la carpeta workspace", "%s does not exist in the workspace folder", "%s không có trong thư mục workspace", "%s não existe na pasta workspace")
K("tl.imp_bad", "El archivo de importación es inválido", "The import file is invalid", "Tệp nhập không hợp lệ", "O arquivo de importação é inválido")
K("tl.imp_ok", "Importados %d juego(s) (los de igual ID se reemplazaron)", "Imported %d game(s) (those with the same ID were replaced)", "Đã nhập %d game (game trùng ID đã bị thay thế)", "Importados %d jogo(s) (os de mesmo ID foram substituídos)")
K("tl.stats_reset", "Estadísticas reiniciadas", "Statistics reset", "Đã đặt lại thống kê", "Estatísticas zeradas")

-- Rendimiento
K("pf.afk", "AFK", "AFK", "AFK", "AFK")
K("pf.nocap", "Tu executor no tiene setfpscap", "Your executor does not have setfpscap", "Executor của bạn không có setfpscap", "O seu executor não tem setfpscap")
K("pf.gc_fail", "collectgarbage no está disponible en tu executor", "collectgarbage is not available in your executor", "collectgarbage không khả dụng trong executor của bạn", "collectgarbage não está disponível no seu executor")
K("pf.render_fail", "No se pudo apagar el renderizado 3D", "Could not turn off 3D rendering", "Không thể tắt kết xuất 3D", "Não foi possível desligar a renderização 3D")
K("pf.noconn", "Tu executor no tiene getconnections", "Your executor does not have getconnections", "Executor của bạn không có getconnections", "O seu executor não tem getconnections")
K("pf.paused_conn", "%d conexiones de RenderStepped pausadas", "%d RenderStepped connections paused", "Đã tạm dừng %d kết nối RenderStepped", "%d conexões de RenderStepped pausadas")
K("pf.apply_fail", [[No se pudo aplicar "%s": %s]], [[Could not apply "%s": %s]], [[Không thể áp dụng "%s": %s]], [[Não foi possível aplicar "%s": %s]])
K("pf.sec_boost", "FPS BOOST", "FPS BOOST", "FPS BOOST", "FPS BOOST")
K("pf.cap_d", "Requiere setfpscap en tu executor", "Requires setfpscap in your executor", "Cần setfpscap trong executor", "Requer setfpscap no seu executor")
K("pf.cap_btn", "Límite: %s", "Cap: %s", "Giới hạn: %s", "Limite: %s")
K("pf.cap_auto", "Auto", "Auto", "Tự động", "Auto")
K("pf.cap_set", "Límite de FPS: %s", "FPS cap: %s", "Giới hạn FPS: %s", "Limite de FPS: %s")
K("pf.sec_levels", "NIVELES", "LEVELS", "CẤP ĐỘ", "NÍVEIS")
K("pf.l1", "Nivel 1", "Level 1", "Cấp 1", "Nível 1")
K("pf.l2", "Nivel 2", "Level 2", "Cấp 2", "Nível 2")
K("pf.l3", "Nivel 3", "Level 3", "Cấp 3", "Nível 3")
K("pf.reset", "Restaurar todo", "Restore all", "Khôi phục tất cả", "Restaurar tudo")
K("pf.applied", "Nivel %d aplicado", "Level %d applied", "Đã áp dụng cấp %d", "Nível %d aplicado")
K("pf.restored", "Rendimiento restaurado", "Performance restored", "Đã khôi phục hiệu năng", "Desempenho restaurado")
K("pf.auto", "Aplicar al entrar", "Apply on join", "Áp dụng khi vào game", "Aplicar ao entrar")
K("pf.auto_d", "Activa tus opciones guardadas después de cargar los scripts", "Turns on your saved options after the scripts load", "Bật các tùy chọn đã lưu sau khi tải script", "Ativa suas opções salvas depois de carregar os scripts")
K("pf.white", "Pantalla blanca", "White screen", "Màn hình trắng", "Tela branca")
K("pf.white_d", "Usa blanco en lugar de negro en la pantalla sólida", "Uses white instead of black on the solid screen", "Dùng màu trắng thay vì đen cho màn hình đặc", "Usa branco em vez de preto na tela sólida")
K("pf.sec_l1", "NIVEL 1 · COMPLETO", "LEVEL 1 · FULL", "CẤP 1 · ĐẦY ĐỦ", "NÍVEL 1 · COMPLETO")
K("pf.sec_l2", "NIVEL 2 · FARM / AFK", "LEVEL 2 · FARM / AFK", "CẤP 2 · FARM / AFK", "NÍVEL 2 · FARM / AFK")
K("pf.sec_l3", "NIVEL 3 · ULTRA (RENDER APAGADO)", "LEVEL 3 · ULTRA (RENDER OFF)", "CẤP 3 · ULTRA (TẮT RENDER)", "NÍVEL 3 · ULTRA (RENDER DESLIGADO)")
K("pf.live", "FPS %d   Ping %d ms   RAM %d MB", "FPS %d   Ping %d ms   RAM %d MB", "FPS %d   Ping %d ms   RAM %d MB", "FPS %d   Ping %d ms   RAM %d MB")

K("tab.cur", "Monedas", "Currencies", "Tiền tệ", "Moedas")
K("cur.scan", "Buscar monedas", "Scan currencies", "Quét tiền tệ", "Buscar moedas")
K("cur.reset", "Reiniciar farm", "Reset farm", "Đặt lại farm", "Zerar farm")
K("cur.filter_ph", "Filtrar por nombre...", "Filter by name...", "Lọc theo tên...", "Filtrar por nome...")
K("cur.profile", "Perfil: %s  -  %d/%d monedas", "Profile: %s  -  %d/%d currencies", "Hồ sơ: %s  -  %d/%d loại tiền", "Perfil: %s  -  %d/%d moedas")
K("cur.noprofile", "Este lugar no tiene perfil. Vincúlalo primero en Scripts.", "This place has no profile. Link it first in Scripts.", "Place này chưa có hồ sơ. Hãy liên kết trong Script trước.", "Este lugar não tem perfil. Vincule primeiro em Scripts.")
K("cur.empty", "Pulsa Buscar monedas en el lobby, o donde veas tus monedas.", "Press Scan currencies in the lobby, or wherever you can see your currencies.", "Nhấn Quét tiền tệ ở sảnh chờ hoặc nơi bạn thấy tiền của mình.", "Toque em Buscar moedas no lobby, ou onde você veja suas moedas.")
K("cur.scan_run", "Buscando monedas...", "Scanning for currencies...", "Đang quét tiền tệ...", "Buscando moedas...")
K("cur.scan_done", "Se encontraron %d valores posibles", "Found %d possible values", "Tìm thấy %d giá trị khả dụng", "Encontrados %d valores possíveis")
K("cur.scan_none", "No se encontró ningún valor numérico. Prueba en el lobby del juego.", "No numeric values found. Try in the game's lobby.", "Không tìm thấy giá trị số nào. Hãy thử ở sảnh chờ của game.", "Nenhum valor numérico encontrado. Tente no lobby do jogo.")
K("cur.need_profile", "Este lugar no tiene perfil: vincúlalo antes de elegir monedas", "This place has no profile: link it before choosing currencies", "Place này chưa có hồ sơ: hãy liên kết trước khi chọn tiền tệ", "Este lugar não tem perfil: vincule antes de escolher moedas")
K("cur.max", "Máximo %d monedas por juego", "Maximum %d currencies per game", "Tối đa %d loại tiền cho mỗi game", "Máximo de %d moedas por jogo")
K("cur.reset_done", "Sesión de farm reiniciada", "Farm session reset", "Đã đặt lại phiên farm", "Sessão de farm zerada")
K("cur.ov", "Monedas en la pantalla sólida", "Currencies on the solid screen", "Tiền tệ trên màn hình đặc", "Moedas na tela sólida")
K("cur.ov_d", "Muestra monedas, ganancias, tiempo, FPS y ping", "Shows currencies, gains, time, FPS and ping", "Hiển thị tiền tệ, lợi nhuận, thời gian, FPS và ping", "Mostra moedas, ganhos, tempo, FPS e ping")
K("ov.on", "Pantalla sólida activa", "Solid screen on", "Màn hình đặc đang bật", "Tela sólida ativa")
K("ov.on3d", "Pantalla sólida activa  ·  render 3D pausado", "Solid screen on  ·  3D rendering paused", "Màn hình đặc đang bật  ·  đã tạm dừng kết xuất 3D", "Tela sólida ativa  ·  renderização 3D pausada")
K("ov.time", "Tiempo de juego", "Play time", "Thời gian chơi", "Tempo de jogo")
K("ov.nocur", "Elige las monedas en la pestaña Monedas", "Choose currencies in the Currencies tab", "Chọn tiền tệ trong tab Tiền tệ", "Escolha as moedas na aba Moedas")
K("ov.farm_ok", "Farmeando", "Farming", "Đang farm", "Farmando")
K("ov.farm_slow", "Lento", "Slow", "Chậm", "Lento")
K("ov.farm_idle", "Sin ganancias", "No gains", "Không có lợi nhuận", "Sem ganhos")
K("e.ext", "Error ajeno al loader: %s | %s", "Error outside the loader: %s | %s", "Lỗi không thuộc loader: %s | %s", "Erro fora do loader: %s | %s")
K("x.nilmath", "un script sumó un valor vacío (nil): dato del juego que aún no cargó o script desactualizado", "a script added an empty value (nil): game data that has not loaded yet or an outdated script", "một script cộng giá trị rỗng (nil): dữ liệu game chưa tải hoặc script đã cũ", "um script somou um valor vazio (nil): dado do jogo ainda não carregado ou script desatualizado")
K("x.buffer", "el script se descargó incompleto o tu executor falla con buffer: se vuelve a descargar", "the script downloaded incomplete or your executor fails with buffer: it will be downloaded again", "script tải về không đầy đủ hoặc executor lỗi với buffer: sẽ tải lại", "o script baixou incompleto ou o seu executor falha com buffer: será baixado de novo")
K("x.module", "un módulo requerido no existe: suele ser del propio juego o de otro script, no del loader", "a required module does not exist: usually from the game itself or another script, not the loader", "một module cần thiết không tồn tại: thường do chính game hoặc script khác, không phải loader", "um módulo necessário não existe: geralmente do próprio jogo ou de outro script, não do loader")

K("ov.show_game", "Mostrar juego", "Show game", "Hiện game", "Mostrar jogo")
K("ov.activate", "Activar pantalla", "Turn screen on", "Bật màn hình", "Ativar tela")
K("e.ext_after", "Error ajeno al loader (%ds después de iniciar %s): %s | %s", "Error outside the loader (%ds after starting %s): %s | %s", "Lỗi không thuộc loader (%ds sau khi khởi động %s): %s | %s", "Erro fora do loader (%ds após iniciar %s): %s | %s")
K("cn.gold", "Oro", "Gold", "Vàng", "Ouro")
K("cn.coin", "Monedas", "Coins", "Xu", "Moedas")
K("cn.gem", "Gemas", "Gems", "Đá quý", "Gemas")
K("cn.cash", "Dinero", "Cash", "Tiền", "Dinheiro")
K("cn.diamond", "Diamantes", "Diamonds", "Kim cương", "Diamantes")
K("cn.crystal", "Cristales", "Crystals", "Tinh thể", "Cristais")
K("cn.shard", "Fragmentos", "Shards", "Mảnh", "Fragmentos")
K("cn.emerald", "Esmeraldas", "Emeralds", "Ngọc lục bảo", "Esmeraldas")
K("cn.ruby", "Rubíes", "Rubies", "Hồng ngọc", "Rubis")
K("cn.sapphire", "Zafiros", "Sapphires", "Ngọc bích", "Safiras")
K("cn.silver", "Plata", "Silver", "Bạc", "Prata")
K("cn.platinum", "Platino", "Platinum", "Bạch kim", "Platina")
K("cn.currency", "Moneda", "Currency", "Tiền tệ", "Moeda")
K("cn.damage", "Daño total", "Total damage", "Tổng sát thương", "Dano total")
K("p.shadows", "Sombras globales", "Global shadows", "Bóng toàn cục", "Sombras globais")
K("p.shadows.d", "Desactiva GlobalShadows", "Turns off GlobalShadows", "Tắt GlobalShadows", "Desativa GlobalShadows")
K("p.lighttech", "Iluminación Compatibility", "Compatibility lighting", "Ánh sáng Compatibility", "Iluminação Compatibility")
K("p.lighttech.d", "Fuerza la tecnología de iluminación más ligera", "Forces the lightest lighting technology", "Ép dùng công nghệ ánh sáng nhẹ nhất", "Força a tecnologia de iluminação mais leve")
K("p.posteffects", "Efectos de post-procesado", "Post-processing effects", "Hiệu ứng hậu kỳ", "Efeitos de pós-processamento")
K("p.posteffects.d", "Bloom, Blur, DepthOfField, SunRays, ColorCorrection", "Bloom, Blur, DepthOfField, SunRays, ColorCorrection", "Bloom, Blur, DepthOfField, SunRays, ColorCorrection", "Bloom, Blur, DepthOfField, SunRays, ColorCorrection")
K("p.decals", "Texturas y calcomanías", "Textures and decals", "Texture và decal", "Texturas e decalques")
K("p.decals.d", "Oculta Decal y Texture", "Hides Decal and Texture", "Ẩn Decal và Texture", "Oculta Decal e Texture")
K("p.materials", "Materiales lisos", "Smooth materials", "Vật liệu trơn", "Materiais lisos")
K("p.materials.d", "Cambia las partes a SmoothPlastic", "Switches parts to SmoothPlastic", "Đổi các part sang SmoothPlastic", "Troca as partes para SmoothPlastic")
K("p.particles", "Partículas, humo y fuego", "Particles, smoke and fire", "Hạt, khói và lửa", "Partículas, fumaça e fogo")
K("p.particles.d", "Apaga ParticleEmitter, Smoke, Fire, Sparkles, Trail y Beam", "Turns off ParticleEmitter, Smoke, Fire, Sparkles, Trail and Beam", "Tắt ParticleEmitter, Smoke, Fire, Sparkles, Trail và Beam", "Desliga ParticleEmitter, Smoke, Fire, Sparkles, Trail e Beam")
K("p.grass", "Hierba del terreno", "Terrain grass", "Cỏ địa hình", "Grama do terreno")
K("p.grass.d", "Terrain.Decoration = false", "Terrain.Decoration = false", "Terrain.Decoration = false", "Terrain.Decoration = false")
K("p.water", "Agua del terreno", "Terrain water", "Nước địa hình", "Água do terreno")
K("p.water.d", "Sin olas ni reflejos", "No waves or reflections", "Không sóng và phản chiếu", "Sem ondas nem reflexos")
K("p.mapdeco", "Decoración del mapa", "Map decorations", "Vật trang trí bản đồ", "Decoração do mapa")
K("p.mapdeco.d", "Oculta árboles, rocas y detalles sin colisión (puede ocultar indicadores)", "Hides trees, rocks and non-collidable details (may hide indicators)", "Ẩn cây, đá và chi tiết không va chạm (có thể ẩn chỉ báo)", "Oculta árvores, pedras e detalhes sem colisão (pode ocultar indicadores)")
K("p.fidelity", "Mallas en modo rendimiento", "Performance-mode meshes", "Mesh ở chế độ hiệu năng", "Malhas em modo desempenho")
K("p.fidelity.d", "RenderFidelity = Performance", "RenderFidelity = Performance", "RenderFidelity = Performance", "RenderFidelity = Performance")
K("p.anchor", "Anclar partes inactivas", "Anchor idle parts", "Neo các part đứng yên", "Ancorar partes inativas")
K("p.anchor.d", "Avanzado: ancla partes quietas que no son de personajes", "Advanced: anchors still parts that are not characters", "Nâng cao: neo các part đứng yên không thuộc nhân vật", "Avançado: ancora partes paradas que não são de personagens")
K("p.collisions", "Colisiones decorativas", "Decorative collisions", "Va chạm vật trang trí", "Colisões decorativas")
K("p.collisions.d", "Avanzado: sin colisión ni contacto en decoración y objetos lejanos pequeños", "Advanced: no collision or touch on decorations and small distant objects", "Nâng cao: tắt va chạm và chạm ở vật trang trí và vật nhỏ ở xa", "Avançado: sem colisão nem toque em decoração e objetos pequenos distantes")
K("p.shadowparts", "Sombras por parte", "Per-part shadows", "Bóng theo part", "Sombras por parte")
K("p.shadowparts.d", "CastShadow = false en todas las partes", "CastShadow = false on all parts", "CastShadow = false cho mọi part", "CastShadow = false em todas as partes")
K("p.clothing", "Ropa y capas de otros avatares", "Other avatars' clothing and layers", "Quần áo và lớp của avatar khác", "Roupas e camadas de outros avatares")
K("p.clothing.d", "Oculta accesorios y ropa 3D de otros jugadores y NPCs", "Hides 3D accessories and clothing of other players and NPCs", "Ẩn phụ kiện và quần áo 3D của người chơi và NPC khác", "Oculta acessórios e roupas 3D de outros jogadores e NPCs")
K("p.quality", "Calidad gráfica mínima", "Minimum graphics quality", "Chất lượng đồ họa tối thiểu", "Qualidade gráfica mínima")
K("p.quality.d", "QualityLevel 1 mientras esté activo", "QualityLevel 1 while enabled", "QualityLevel 1 khi đang bật", "QualityLevel 1 enquanto ativo")
K("p.blackscreen", "Pantalla sólida", "Solid screen", "Màn hình đặc", "Tela sólida")
K("p.blackscreen.d", "Cubre la pantalla con negro o blanco", "Covers the screen with black or white", "Phủ màn hình bằng màu đen hoặc trắng", "Cobre a tela com preto ou branco")
K("p.indicator", "Indicador ligero", "Light indicator", "Chỉ báo nhẹ", "Indicador leve")
K("p.indicator.d", "FPS, ping y tiempo AFK en pantalla", "FPS, ping and AFK time on screen", "FPS, ping và thời gian AFK trên màn hình", "FPS, ping e tempo AFK na tela")
K("p.freezecam", "Congelar cámara", "Freeze camera", "Đóng băng camera", "Congelar câmera")
K("p.freezecam.d", "Deja la cámara fija (Scriptable)", "Keeps the camera fixed (Scriptable)", "Giữ camera cố định (Scriptable)", "Mantém a câmera fixa (Scriptable)")
K("p.hide3d", "Ocultar mundo 3D", "Hide 3D world", "Ẩn thế giới 3D", "Ocultar mundo 3D")
K("p.hide3d.d", "Transparencia total del mapa y personajes", "Full transparency for the map and characters", "Trong suốt hoàn toàn bản đồ và nhân vật", "Transparência total do mapa e personagens")
K("p.hideui", "Ocultar interfaces del juego", "Hide game interfaces", "Ẩn giao diện của game", "Ocultar interfaces do jogo")
K("p.hideui.d", "Desactiva los ScreenGui que no son del loader", "Disables ScreenGuis that are not the loader's", "Tắt các ScreenGui không thuộc loader", "Desativa os ScreenGuis que não são do loader")
K("p.pauseanim", "Pausar animaciones", "Pause animations", "Tạm dừng hoạt ảnh", "Pausar animações")
K("p.pauseanim.d", "Detiene las animaciones de personajes y NPCs", "Stops character and NPC animations", "Dừng hoạt ảnh của nhân vật và NPC", "Para as animações de personagens e NPCs")
K("p.mute", "Silenciar audio", "Mute audio", "Tắt âm thanh", "Silenciar áudio")
K("p.mute.d", "Pone en 0 el volumen de todos los sonidos", "Sets the volume of all sounds to 0", "Đặt âm lượng mọi âm thanh về 0", "Coloca o volume de todos os sons em 0")
K("p.gc", "Limpieza de memoria", "Memory cleanup", "Dọn bộ nhớ", "Limpeza de memória")
K("p.gc.d", "collectgarbage cada 30 segundos", "collectgarbage every 30 seconds", "collectgarbage mỗi 30 giây", "collectgarbage a cada 30 segundos")
K("p.bgcap", "FPS bajos en segundo plano", "Low FPS in background", "FPS thấp khi chạy nền", "FPS baixo em segundo plano")
K("p.bgcap.d", "Reduce el límite de FPS si la ventana pierde el foco", "Lowers the FPS cap when the window loses focus", "Giảm giới hạn FPS khi cửa sổ mất tiêu điểm", "Reduz o limite de FPS quando a janela perde o foco")
K("p.render3d", "Apagar renderizado 3D", "Turn off 3D rendering", "Tắt kết xuất 3D", "Desligar renderização 3D")
K("p.render3d.d", "Set3dRenderingEnabled(false)", "Set3dRenderingEnabled(false)", "Set3dRenderingEnabled(false)", "Set3dRenderingEnabled(false)")
K("p.pauserender", "Pausar RenderStepped", "Pause RenderStepped", "Tạm dừng RenderStepped", "Pausar RenderStepped")
K("p.pauserender.d", "Avanzado: desactiva conexiones visuales del juego", "Advanced: disables the game's visual connections", "Nâng cao: tắt các kết nối hình ảnh của game", "Avançado: desativa conexões visuais do jogo")


---------------------------------------------------------------------
-- Registro
---------------------------------------------------------------------
local fullLog = {}
local uiHook -- se asigna cuando existe la interfaz

local TAGS = { ok = "[OK]", warn = "[!]", error = "[X]", info = "[i]" }

local function log(kind, key, ...)
    local msg = T(key, ...)
    table.insert(fullLog, os.date("%H:%M:%S ") .. (TAGS[kind] or "[i]") .. " " .. msg)
    while #fullLog > MAX_LOG do table.remove(fullLog, 1) end
    if kind == "error" or kind == "warn" then
        warn("[MultiLoader] " .. msg)
    else
        print("[MultiLoader] " .. msg)
    end
    if uiHook then pcall(uiHook, kind, msg) end
    return msg
end

local function logRaw(line) -- solo al registro interno (trazas largas)
    table.insert(fullLog, os.date("%H:%M:%S ") .. "    " .. tostring(line))
    while #fullLog > MAX_LOG do table.remove(fullLog, 1) end
end

---------------------------------------------------------------------
-- Configuración
---------------------------------------------------------------------
local DEFAULT = {
    version = 5,
    autorun = true,
    theme = "glass",
    autoMinimize = true,
    blur = true,
    useCache = true,
    compat = true,
    waitChar = true,
    persist = true,
    rejoin = { onDisconnect = true, onExecFail = false, sameServer = true, delay = 5, maxTries = 5 },
    games = {
        ["17046374415"] = {
            name = "Juego 1",
            scripts = {
                {
                    name = "GoombaHub",
                    url = "https://raw.githubusercontent.com/JustLevel/goombahub/main/goombahub.lua",
                    pre = 'getgenv().script_key = "IsCPBGiFyxFfBHGPqhisrZmaYmeJUzvV"',
                    enabled = true, verify = true, delay = 0, vigilar = false, rejoin = false,
                },
            },
        },
        ["8304191830"] = {
            name = "Juego 2",
            scripts = {
                {
                    name = "crazy",
                    url = "https://raw.githubusercontent.com/weziiotez-dev/xt-hub/main/crazy.lua",
                    pre = "", enabled = true, verify = true, delay = 3, vigilar = false, rejoin = false,
                },
                {
                    name = "BuangHub",
                    url = "https://raw.githubusercontent.com/buang5516/buanghub/main/BUANGHUB.lua",
                    pre = "", enabled = true, verify = true, delay = 0, vigilar = false, rejoin = false,
                },
            },
        },
    },
}

local function validId(id) return id == "*" or id:match("^%d+$") ~= nil end

-- Valida y normaliza cualquier configuración (archivo, importación, memoria)
local function sanitize(data)
    local r = type(data.rejoin) == "table" and data.rejoin or {}
    local w = type(data.webhook) == "table" and data.webhook or {}
    local fu = type(data.fuse) == "table" and data.fuse or {}
    local fz = type(data.freeze) == "table" and data.freeze or {}
    local sc = type(data.schedule) == "table" and data.schedule or {}
    local ck = type(data.clicker) == "table" and data.clicker or {}
    local ch = type(data.crosshair) == "table" and data.crosshair or {}
    local af = type(data.afkActive) == "table" and data.afkActive or {}
    local ak = type(data.autokey) == "table" and data.autokey or {}
    local cm = type(data.camera) == "table" and data.camera or {}
    local hd = type(data.hud) == "table" and data.hud or {}
    local gl = type(data.goal) == "table" and data.goal or {}
    local mvd = type(data.move) == "table" and data.move or {}
    local function sub(t) return type(t) == "table" and t or {} end
    local msp, mjp, mzm, mtp = sub(mvd.speed), sub(mvd.jump), sub(mvd.zoom), sub(mvd.tp)
    local function keyName(v, d)
        if type(v) == "string" and v:match("^%w+$") then
            local ok, e = pcall(function() return Enum.KeyCode[v] end)
            if ok and e then return v end
        end
        return d
    end
    local out = {
        version = 5,
        autorun = data.autorun ~= false,
        theme = (data.theme == "glass" or data.theme == "dark" or data.theme == "logo") and data.theme or "glass",
        autoMinimize = data.autoMinimize ~= false,
        blur = data.blur ~= false,
        lang = (data.lang == "en" or data.lang == "vi" or data.lang == "pt") and data.lang or "es",
        censor = data.censor == true,
        ovInfo = data.ovInfo ~= false,
        byUniverse = data.byUniverse ~= false,
        perfAuto = data.perfAuto == true,
        perfWhite = data.perfWhite == true,
        fpsCap = clamp(math.floor(tonumber(data.fpsCap) or 0), 0, 999),
        useCache = data.useCache ~= false,
        compat = data.compat ~= false,
        waitChar = data.waitChar ~= false,
        persist = data.persist ~= false,
        selfPath = type(data.selfPath) == "string" and data.selfPath or nil,
        antiAfk = data.antiAfk ~= false,
        detectExternal = data.detectExternal ~= false,
        label = type(data.label) == "string" and data.label:sub(1, 24) or "",
        webhook = {
            enabled = w.enabled == true,
            url = type(w.url) == "string" and w.url or "",
            fail = w.fail ~= false, limit = w.limit ~= false, dc = w.dc ~= false,
            report = clamp(math.floor(tonumber(w.report) or 0), 0, 1440),
        },
        fuse = { enabled = fu.enabled ~= false, max = clamp(math.floor(tonumber(fu.max) or 3), 1, 20), hours = clamp(math.floor(tonumber(fu.hours) or 6), 1, 48) },
        freeze = {
            enabled = fz.enabled == true,
            minutes = clamp(math.floor(tonumber(fz.minutes) or 4), 1, 60),
            fps = clamp(math.floor(tonumber(fz.fps) or 2), 0, 30),
            mem = clamp(math.floor(tonumber(fz.mem) or 0), 0, 16000),
        },
        schedule = { enabled = sc.enabled == true, hours = clamp(tonumber(sc.hours) or 6, 0.5, 48) },
        sstats = {},
        curOv = {},
        clicker = {
            enabled = ck.enabled == true,
            cps = clamp(math.floor(tonumber(ck.cps) or 20), 1, 200),
            mode = (ck.mode == "center" or ck.mode == "fixed" or ck.mode == "points") and ck.mode or "mouse",
            button = ck.button == 2 and 2 or 1,
            key = (type(ck.key) == "string" and ck.key:match("^%w+$") and pcall(function() return Enum.KeyCode[ck.key] end)
                and Enum.KeyCode[ck.key] ~= nil) and ck.key or "F6",
            x = tonumber(ck.x), y = tonumber(ck.y),
            humanize = ck.humanize == true,
            pauseOnUi = ck.pauseOnUi ~= false,
            trigger = ck.trigger == "hold" and "hold" or "toggle",
            points = (function()
                local pts = {}
                for _, pt in ipairs(type(ck.points) == "table" and ck.points or {}) do
                    if #pts < 8 and type(pt) == "table" and tonumber(pt.x) and tonumber(pt.y) then
                        pts[#pts + 1] = { x = tonumber(pt.x), y = tonumber(pt.y) }
                    end
                end
                return pts
            end)(),
            stopMin = clamp(math.floor(tonumber(ck.stopMin) or 0), 0, 720),
        },
        autokey = {
            enabled = ak.enabled == true,
            key = keyName(ak.key, "E"),
            toggleKey = keyName(ak.toggleKey, "F7"),
            ms = clamp(math.floor(tonumber(ak.ms) or 1000), 50, 60000),
        },
        uiKey = keyName(data.uiKey, "RightShift"),
        move = {
            speed = { enabled = msp.enabled == true, value = clamp(math.floor(tonumber(msp.value) or 32), 8, 300) },
            jump = { enabled = mjp.enabled == true, value = clamp(math.floor(tonumber(mjp.value) or 60), 20, 300) },
            zoom = { enabled = mzm.enabled == true, max = clamp(math.floor(tonumber(mzm.max) or 500), 50, 10000) },
            tp = { enabled = mtp.enabled == true, mode = mtp.mode == "ctrl" and "ctrl" or "tap" },
            back = mvd.back == true,
            only = mvd.only ~= false, -- por defecto solo actúa en los juegos que se activen
            allow = (function()
                local out, n = {}, 0
                for k, v in pairs(sub(mvd.allow)) do
                    if n < 40 and type(k) == "string" and v == true then n = n + 1; out[k] = true end
                end
                return out
            end)(),
            pos = (function()
                local out, n = {}, 0
                for k, v in pairs(sub(mvd.pos)) do
                    if n < 40 and type(k) == "string" and type(v) == "table"
                        and tonumber(v.x) and tonumber(v.y) and tonumber(v.z) then
                        n = n + 1
                        out[k] = { x = tonumber(v.x), y = tonumber(v.y), z = tonumber(v.z) }
                    end
                end
                return out
            end)(),
        },
        goal = {
            enabled = gl.enabled == true,
            currency = type(gl.currency) == "string" and gl.currency:sub(1, 40) or "",
            target = clamp(tonumber(gl.target) or 0, 0, 1e15),
            stop = gl.stop == true,
        },
        camera = { enabled = cm.enabled == true, fov = clamp(math.floor(tonumber(cm.fov) or 70), 30, 120) },
        hud = {
            enabled = hd.enabled == true,
            corner = (hd.corner == "tl" or hd.corner == "bl" or hd.corner == "br") and hd.corner or "tr",
            opacity = clamp(math.floor(tonumber(hd.opacity) or 85), 20, 100),
        },
        crosshair = {
            enabled = ch.enabled == true,
            style = (ch.style == "crossdot" or ch.style == "dot" or ch.style == "circle" or ch.style == "tshape" or ch.style == "x" or ch.style == "square") and ch.style or "cross",
            color = (type(ch.color) == "string" and ch.color:match("^#%x%x%x%x%x%x$")) and ch.color:upper() or "#00FF66",
            size = clamp(math.floor(tonumber(ch.size) or 10), 2, 80),
            thickness = clamp(math.floor(tonumber(ch.thickness) or 2), 1, 8),
            gap = clamp(math.floor(tonumber(ch.gap) or 4), 0, 40),
            dotSize = clamp(math.floor(tonumber(ch.dotSize) or 3), 0, 12),
            opacity = clamp(math.floor(tonumber(ch.opacity) or 100), 10, 100),
            outline = ch.outline ~= false,
            ox = clamp(math.floor(tonumber(ch.ox) or 0), -300, 300),
            oy = clamp(math.floor(tonumber(ch.oy) or 0), -300, 300),
            pulse = ch.pulse == true,
            lockedOnly = ch.lockedOnly == true,
            hideCursor = ch.hideCursor == true,
        },
        afkActive = {
            enabled = af.enabled == true,
            every = clamp(math.floor(tonumber(af.every) or 60), 15, 300),
            jump = af.jump == true,
        },
        rejoin = {
            onDisconnect = r.onDisconnect ~= false,
            onExecFail = r.onExecFail == true,
            sameServer = r.sameServer ~= false,
            delay = clamp(tonumber(r.delay) or 5, 0, 120),
            maxTries = clamp(math.floor(tonumber(r.maxTries) or 5), 1, 50),
        },
        games = {},
        perf = {},
        stats = { runs = 0, ok = 0, fail = 0, retries = 0, rejoins = 0 },
    }
    if type(data.perf) == "table" then
        for k, v in pairs(data.perf) do
            if type(k) == "string" and v == true then out.perf[k] = true end
        end
    end
    if type(data.curOv) == "table" then
        for key, list in pairs(data.curOv) do
            if type(key) == "string" and type(list) == "table" then
                local nl = {}
                for _, c in ipairs(list) do
                    if #nl < 8 and type(c) == "table" and type(c.n) == "string" and type(c.p) == "string"
                        and (c.k == "v" or c.k == "a" or c.k == "g") then
                        nl[#nl + 1] = {
                            n = c.n, k = c.k, p = c.p,
                            a = type(c.a) == "string" and c.a or nil,
                            ic = type(c.ic) == "string" and c.ic or nil,
                            em = type(c.em) == "string" and c.em or nil,
                        }
                    end
                end
                out.curOv[key] = nl
            end
        end
    end
    if type(data.sstats) == "table" then
        local n = 0
        for name, v in pairs(data.sstats) do
            if n < 80 and type(name) == "string" and type(v) == "table" then
                n = n + 1
                out.sstats[name] = {
                    ok = math.max(0, math.floor(tonumber(v.ok) or 0)),
                    fail = math.max(0, math.floor(tonumber(v.fail) or 0)),
                    streak = math.max(0, math.floor(tonumber(v.streak) or 0)),
                    t = tonumber(v.t), tf = tonumber(v.tf),
                }
            end
        end
    end
    if type(data.stats) == "table" then
        for k in pairs(out.stats) do out.stats[k] = math.max(0, math.floor(tonumber(data.stats[k]) or 0)) end
    end
    if type(data.games) == "table" then
        for rawId, g in pairs(data.games) do
            local id = tostring(rawId)
            if validId(id) and type(g) == "table" then
                local ng = {
                    name = (type(g.name) == "string" and g.name ~= "") and g.name
                        or (id == "*" and "Todos los juegos" or ("Juego " .. id)),
                    scripts = {},
                    ids = {},
                    uni = {},
                    cur = {},
                }
                if type(g.ids) == "table" then
                    local seen = {}
                    for _, x in ipairs(g.ids) do
                        x = tostring(x)
                        if x:match("^%d+$") and x ~= id and not seen[x] then
                            seen[x] = true
                            table.insert(ng.ids, x)
                        end
                    end
                end
                if type(g.uni) == "table" then
                    local seenU = {}
                    for _, x in ipairs(g.uni) do
                        x = tostring(x)
                        if x:match("^%d+$") and not seenU[x] then
                            seenU[x] = true
                            table.insert(ng.uni, x)
                        end
                    end
                end
                if type(g.cur) == "table" then
                    for _, c in ipairs(g.cur) do
                        if #ng.cur < 8 and type(c) == "table" and type(c.n) == "string" and type(c.p) == "string"
                            and (c.k == "v" or c.k == "a" or c.k == "g") then
                            table.insert(ng.cur, {
                                n = c.n, k = c.k, p = c.p,
                                a = type(c.a) == "string" and c.a or nil,
                                ic = type(c.ic) == "string" and c.ic or nil,
                                em = type(c.em) == "string" and c.em or nil,
                            })
                        end
                    end
                end
                if type(g.scripts) == "table" then
                    for _, s in ipairs(g.scripts) do
                        if type(s) == "table" and type(s.name) == "string" and type(s.url) == "string" then
                            table.insert(ng.scripts, {
                                name = s.name,
                                url = s.url,
                                pre = type(s.pre) == "string" and s.pre or "",
                                enabled = s.enabled ~= false,
                                verify = s.verify ~= false,
                                delay = math.max(0, tonumber(s.delay) or 0),
                                vigilar = s.vigilar == true,
                                rejoin = s.rejoin == true,
                                sig = (type(s.sig) == "string" and s.sig ~= "") and s.sig or nil,
                                waitFor = (type(s.waitFor) == "string" and s.waitFor ~= "") and s.waitFor or nil,
                            })
                        end
                    end
                end
                out.games[id] = ng
            end
        end
    end
    return out
end

-- Dos archivos: MultiLoader_config.json (compartido: juegos, scripts, webhook, tema)
-- y MultiLoader/account_<UserId>.json (propio de cada cuenta: rendimiento, rejoin, estadísticas, etc.)
local CfgIO = {}
CfgIO.account = { "autorun", "autoMinimize", "blur", "censor", "ovInfo", "perfAuto", "perfWhite", "fpsCap",
    "waitChar", "persist", "selfPath", "rejoin", "perf", "stats", "sstats", "curOv", "clicker", "crosshair", "afkActive", "autokey", "camera", "hud", "goal", "uiKey", "move", "antiAfk", "freeze", "schedule", "label" }
CfgIO.shared = { "version", "theme", "lang", "useCache", "compat", "byUniverse", "detectExternal",
    "fuse", "webhook", "games" }

function CfgIO.read(path)
    if not (isfile and readfile) then return nil end
    local ok, d = pcall(function()
        if isfile(path) then return HttpService:JSONDecode(readfile(path)) end
    end)
    if ok and type(d) == "table" then return d end
end

CfgIO.existed = false
local function loadConfig()
    local shared, acc = CfgIO.read(FILE), CfgIO.read(ACCOUNT_FILE)
    CfgIO.existed = shared ~= nil
    local data
    if shared or acc then
        data = {}
        for k, v in pairs(shared or {}) do data[k] = v end -- el compartido sirve de plantilla
        if acc then
            for _, k in ipairs(CfgIO.account) do
                if acc[k] ~= nil then data[k] = acc[k] end
            end
        else
            data.stats, data.sstats, data.label = nil, nil, nil -- cuenta nueva: contadores en cero
        end
    end
    return sanitize(data or env.__LOADER_CFG or DEFAULT)
end

local cfg = loadConfig()
setLang(cfg.lang)
local stats = cfg.stats

local function sstat(name)
    local t = cfg.sstats[name]
    if not t then t = { ok = 0, fail = 0, streak = 0 }; cfg.sstats[name] = t end
    return t
end

-- Huella del contenido compartido: solo se reescribe el archivo común si cambió algo,
-- y los juegos que no tocó esta cuenta se conservan tal como los dejó otra cuenta.
function CfgIO.take()
    local snap = { games = {}, keys = {} }
    for id, g in pairs(cfg.games) do snap.games[id] = HttpService:JSONEncode(g) end
    for _, k in ipairs(CfgIO.shared) do
        if k ~= "games" then snap.keys[k] = HttpService:JSONEncode({ cfg[k] }) end
    end
    return snap
end
CfgIO.snap = CfgIO.take() -- base conocida; si el archivo no existía, la primera escritura es obligatoria
CfgIO.needWrite = not CfgIO.existed

function CfgIO.equal(a, b)
    for id, v in pairs(a.games) do if b.games[id] ~= v then return false end end
    for id, v in pairs(b.games) do if a.games[id] ~= v then return false end end
    for k, v in pairs(a.keys) do if b.keys[k] ~= v then return false end end
    return true
end

-- Trae a la memoria los juegos que otra cuenta agregó al archivo compartido (usado antes de importar)
function CfgIO.refresh()
    local disk = CfgIO.read(FILE)
    if not (disk and type(disk.games) == "table") then return end
    local ok, clean = pcall(sanitize, { games = disk.games })
    if not (ok and clean) then return end
    for id, g in pairs(clean.games) do
        if cfg.games[id] == nil and not (CfgIO.snap and CfgIO.snap.games[id] ~= nil) then
            cfg.games[id] = g
            if CfgIO.snap then CfgIO.snap.games[id] = HttpService:JSONEncode(g) end
        end
    end
end

function CfgIO.write()
    local snap = CfgIO.take()
    if not CfgIO.needWrite and CfgIO.snap and CfgIO.equal(CfgIO.snap, snap) then return end
    local disk = CfgIO.read(FILE) or {}
    local out = {}
    for k, v in pairs(disk) do out[k] = v end
    for _, k in ipairs(CfgIO.shared) do
        if k ~= "games" then out[k] = cfg[k] end
    end
    local dg = type(disk.games) == "table" and disk.games or {}
    local games = {}
    for id, g in pairs(cfg.games) do
        local untouched = CfgIO.snap and CfgIO.snap.games[id] == snap.games[id]
        games[id] = (untouched and dg[id] ~= nil) and dg[id] or g
    end
    for id, g in pairs(dg) do -- juegos creados por otra cuenta
        if cfg.games[id] == nil and not (CfgIO.snap and CfgIO.snap.games[id] ~= nil) then games[id] = g end
    end
    out.games = games
    writefile(FILE, HttpService:JSONEncode(out))
    CfgIO.snap, CfgIO.needWrite = snap, false
end

local function saveConfig()
    env.__LOADER_CFG = cfg
    if not writefile then return end
    local ok = pcall(function()
        if makefolder and isfolder and not isfolder(GUARD_DIR) then makefolder(GUARD_DIR) end
        local acc = {}
        for _, k in ipairs(CfgIO.account) do acc[k] = cfg[k] end
        writefile(ACCOUNT_FILE, HttpService:JSONEncode(acc))
        CfgIO.write()
    end)
    if not ok then log("warn", "e.save_fail") end
end

---------------------------------------------------------------------
-- Compatibilidad: búsqueda de funciones, alias, aviso y errores
---------------------------------------------------------------------
local function lookup(path)
    local v
    for i, part in ipairs(string.split(path, ".")) do
        if i == 1 then
            v = env[part]
            if v == nil then v = _G[part] end
        else
            if type(v) ~= "table" then return nil end
            v = v[part]
        end
        if v == nil then return nil end
    end
    return v
end

-- Crea nombres alternativos para funciones que algunos executors llaman distinto
local function applyShims()
    local function alias(name, ...)
        if lookup(name) ~= nil then return end
        for _, p in ipairs({ ... }) do
            local f = lookup(p)
            if type(f) == "function" then env[name] = f return end
        end
    end
    alias("request", "http_request", "syn.request", "http.request", "fluxus.request")
    alias("http_request", "request", "syn.request", "http.request", "fluxus.request")
    alias("setclipboard", "toclipboard", "set_clipboard", "Clipboard.set", "syn.write_clipboard")
    alias("queue_on_teleport", "syn.queue_on_teleport", "fluxus.queue_on_teleport")
    alias("gethui", "get_hidden_gui")
    alias("identifyexecutor", "getexecutorname")
    alias("protect_gui", "syn.protect_gui", "protectgui")
    if lookup("cloneref") == nil then env.cloneref = function(x) return x end end
    if lookup("identifyexecutor") == nil then env.identifyexecutor = function() return "Desconocido" end end
    if lookup("gethui") == nil then env.gethui = function() return game:GetService("CoreGui") end end
end
if cfg.compat then pcall(applyShims) end

-- Funciones que los scripts suelen necesitar y que no todos los executors tienen
local NEEDS = {
    "hookfunction", "hookmetamethod", "getrawmetatable", "setreadonly", "make_writeable",
    "firetouchinterest", "fireclickdetector", "fireproximityprompt", "firesignal",
    "getconnections", "getgc", "getsenv", "getupvalues", "getupvalue", "setupvalue",
    "getconstants", "Drawing", "setclipboard", "queue_on_teleport", "writefile",
    "readfile", "isfile", "listfiles", "makefolder", "request", "getcustomasset",
    "setfpscap", "checkcaller", "newcclosure", "getnamecallmethod", "setnamecallmethod",
    "decompile", "saveinstance", "getnilinstances", "getinstances", "sethiddenproperty",
    "gethiddenproperty", "setthreadidentity", "getthreadidentity", "clonefunction",
    "getloadedmodules", "getscripts", "mouse1click", "gethui", "cloneref",
}

-- Busca en el código del script las funciones que tu executor no tiene
local function preflight(src, name)
    local missing = {}
    for _, fname in ipairs(NEEDS) do
        local pat = "%f[%w_]" .. (fname:gsub("%.", "%%.")) .. "%f[^%w_]"
        if src:find(pat) and lookup(fname) == nil then
            table.insert(missing, fname)
        end
    end
    if #missing > 0 then
        log("warn", "e.preflight", name, table.concat(missing, ", "))
    end
end

-- Traduce errores técnicos a una causa probable
local function explain(err)
    err = tostring(err or "")
    local low = err:lower()
    local fn = err:match("attempt to call a nil value %(global '([^']+)'%)")
        or err:match("attempt to call a nil value %(field '([^']+)'%)")
        or err:match("attempt to call a nil value %(method '([^']+)'%)")
    if fn then return T("x.missing_fn", fn) end
    if low:find("module not found", 1, true) then return T("x.module") end
    if low:find("out of bounds", 1, true) or low:find("buffer", 1, true) then return T("x.buffer") end
    if low:find("perform arithmetic", 1, true) and low:find("on nil", 1, true) then return T("x.nilmath") end
    local code = err:match("HTTP (%d%d%d)")
    if code then
        if code == "404" then return T("x.404") end
        if code == "403" or code == "401" then return T("x.403", code) end
        if code == "429" then return T("x.429") end
        if code:sub(1, 1) == "5" then return T("x.5xx", code) end
        return T("x.http", code)
    end
    if low:find("http timeout", 1, true) then return T("x.slow") end
    if low:find("empty response", 1, true) then return T("x.empty") end
    if low:find("exhausted allowed execution time") or low:find("script timeout") then return T("x.loop") end
    if low:find("attempt to index nil") or low:find("attempt to index a nil value") then return T("x.nilidx") end
    if low:find("stack overflow") or low:find("too many c levels") then return T("x.stack") end
    if low:find("attempt to compare") or low:find("attempt to perform arithmetic")
        or low:find("attempt to concatenate") then
        return T("x.data")
    end
    if low:find("capability") or low:find("lacking") or low:find("not authorized") then return T("x.perm") end
    if low:find("key") and (low:find("invalid") or low:find("expired") or low:find("incorrect") or low:find("blacklist")) then
        return T("x.key")
    end
    if low:find("httpservice") or low:find("http requests are not enabled") then return T("x.httpblock") end
    return T("x.generic")
end

local function firstLine(s)
    s = tostring(s)
    local l = s:match("[^\n]+") or s
    if #l > 170 then l = l:sub(1, 167) .. "..." end
    return l
end

---------------------------------------------------------------------
-- HTTP, archivos locales y copia de respaldo
---------------------------------------------------------------------
local function safeIndex(obj, key)
    local ok, v = pcall(function() return obj[key] end)
    if ok then return v end
end

local function getHttpFunction()
    if safeIndex(game, "HttpGet") then
        return function(url) return game:HttpGet(url) end
    end
    local req = lookup("request") or lookup("http_request") or lookup("syn.request")
        or lookup("http.request") or lookup("fluxus.request")
    if type(req) == "function" then
        return function(url)
            local r = req({ Url = url, Method = "GET" })
            if r and r.StatusCode == 200 then return r.Body end
            error("HTTP " .. tostring(r and r.StatusCode or "sin respuesta"))
        end
    end
end

local httpGet = getHttpFunction()
if type(loadstring) ~= "function" or not httpGet then
    return warn("[MultiLoader] Tu executor no soporta loadstring/HTTP")
end

local function isValid(res)
    if type(res) ~= "string" or #res < 20 then return false end
    local head = res:sub(1, 100):lower()
    return not head:match("^%s*404")
        and not head:match("^%s*<!doctype")
        and not head:match("^%s*<html")
end

local function isUrl(s) return type(s) == "string" and s:match("^https?://") ~= nil end

local function isLocalFile(s)
    if isUrl(s) or not (isfile and readfile) then return false end
    local ok, r = pcall(isfile, s)
    return ok and r == true
end

-- Descarga con límite de tiempo. Devuelve (cuerpo, error)
local function fetch(url)
    local body, err, done = nil, nil, false
    task.spawn(function()
        local ok, res = pcall(httpGet, url)
        if ok then body = res else err = tostring(res) end
        done = true
    end)
    local t0 = os.clock()
    while not done and os.clock() - t0 < HTTP_TIMEOUT do task.wait(0.1) end
    if not done then err = "http timeout" end
    return body, err
end

local getProfileKey -- se asigna más abajo (necesita currentGameKey)

---------------------------------------------------------------------
-- Avisos por webhook (Discord, o cualquier URL https que acepte JSON)
---------------------------------------------------------------------
local Hook = { last = {} }

function Hook.label()
    return (cfg.label ~= "" and cfg.label) or LP.Name
end

function Hook.send(text)
    local w = cfg.webhook
    if not (w and type(w.url) == "string" and w.url:match("^https://")) then return false end
    local req = lookup("request") or lookup("http_request") or lookup("syn.request")
        or lookup("http.request") or lookup("fluxus.request")
    if type(req) ~= "function" then return false end
    text = tostring(text):sub(1, 1900)
    task.spawn(function()
        pcall(req, {
            Url = w.url, Method = "POST",
            Headers = { ["Content-Type"] = "application/json" },
            Body = HttpService:JSONEncode({ content = text, text = text, username = "MultiLoader" }),
        })
    end)
    return true
end

-- kind: "fail" | "limit" | "dc" | "info" | "report"
local function notify(kind, msg)
    local w = cfg.webhook
    if not (w and w.enabled and w.url ~= "") then return end
    if (kind == "fail" and not w.fail) or (kind == "limit" and not w.limit) or (kind == "dc" and not w.dc) then return end
    local key = kind .. tostring(msg)
    if Hook.last[key] and os.clock() - Hook.last[key] < 60 then return end -- evita avisos repetidos
    Hook.last[key] = os.clock()
    local okK, gk = pcall(function() return getProfileKey and getProfileKey() end)
    local g = okK and gk and cfg.games[gk]
    Hook.send(("[%s] %s (%s)\n%s"):format(Hook.label(), g and g.name or "?", tostring(game.PlaceId), tostring(msg)))
end

local function safeName(s) return (tostring(s):gsub("[^%w_%-]", "_")) end

-- La copia local se separa por perfil/juego para que dos juegos con scripts del mismo nombre no se pisen
local function cachePath(name)
    local prof
    if getProfileKey then
        local ok, k = pcall(getProfileKey)
        if ok and k then prof = k end
    end
    prof = prof or tostring(game.PlaceId)
    -- en minúsculas: en sistemas que no distinguen mayúsculas "Main" y "main" chocarían
    return CACHE_DIR .. "/" .. safeName(prof):lower() .. "__" .. safeName(name):lower() .. ".lua"
end

-- Ruta de la v6.4 inicial (con mayúsculas), solo lectura
local function mixedCachePath(name)
    local prof
    if getProfileKey then
        local ok, k = pcall(getProfileKey)
        if ok and k then prof = k end
    end
    return CACHE_DIR .. "/" .. safeName(prof or tostring(game.PlaceId)) .. "__" .. safeName(name) .. ".lua"
end

-- Ruta antigua (solo lectura, para no perder copias guardadas por versiones anteriores)
local function legacyCachePath(name)
    return CACHE_DIR .. "/" .. safeName(name) .. ".lua"
end

local function canCache()
    return writefile and readfile and isfile and makefolder and isfolder
end

local function saveCache(name, src)
    if not canCache() then return end
    pcall(function()
        if not isfolder(CACHE_DIR) then makefolder(CACHE_DIR) end
        writefile(cachePath(name), src)
    end)
end

local function readCache(name)
    if not canCache() then return end
    local ok, res = pcall(function()
        local p = cachePath(name)
        if isfile(p) then return readfile(p) end
        local mixed = mixedCachePath(name)
        if isfile(mixed) then return readfile(mixed) end
        local old = legacyCachePath(name)
        if isfile(old) then return readfile(old) end
    end)
    if ok and isValid(res) then return res end
end

-- Devuelve (código, noGuardarCopia)
local function download(s)
    if not isUrl(s.url) then
        if isLocalFile(s.url) then
            local ok, res = pcall(readfile, s.url)
            if ok and type(res) == "string" and #res > 0 then return res, true end
        end
        return nil
    end

    local lastErr
    for i = 1, MAX_DOWNLOAD_TRIES do
        local res, err = fetch(s.url)
        if isValid(res) then
            if cfg.useCache then
                local old = readCache(s.name)
                if old then
                    env.__ML_SHORT = env.__ML_SHORT or {}
                    if #old > 800 and #res < #old * 0.3 and env.__ML_SHORT[s.name] ~= #res then
                        -- mucho más corta que la copia guardada: probablemente una página de error.
                        -- Si el servidor devuelve lo mismo otra vez, se acepta como actualización real.
                        env.__ML_SHORT[s.name] = #res
                        log("warn", "e.dl_short", s.name, #res, #old)
                        return old, true
                    elseif res ~= old then
                        log("info", "e.updated", s.name, #old, #res)
                    end
                end
            end
            return res, false
        end
        lastErr = err or "empty response"
        log("warn", "e.dl_fail", s.name, i, MAX_DOWNLOAD_TRIES, explain(lastErr))
        if i < MAX_DOWNLOAD_TRIES then task.wait(2 ^ i) end
    end
    if cfg.useCache then
        local c = readCache(s.name)
        if c then
            log("warn", "e.dl_cache", s.name)
            return c, true
        end
    end
end

---------------------------------------------------------------------
-- Interfaces nuevas (verificación de arranque)
---------------------------------------------------------------------
local function getContainers()
    local list = {}
    pcall(function() table.insert(list, game:GetService("CoreGui")) end)
    pcall(function() if gethui then table.insert(list, gethui()) end end)
    pcall(function()
        local pg = LP:FindFirstChildOfClass("PlayerGui")
        if pg then table.insert(list, pg) end
    end)
    return list
end

local function snapshot()
    local set = {}
    for _, c in ipairs(getContainers()) do
        pcall(function()
            for _, d in ipairs(c:GetChildren()) do set[d] = true end
        end)
    end
    return set
end

local function newGuis(before)
    local out = {}
    for _, c in ipairs(getContainers()) do
        pcall(function()
            for _, d in ipairs(c:GetChildren()) do
                if not before[d] and d:IsA("ScreenGui") then table.insert(out, d) end
            end
        end)
    end
    return out
end

-- Una interfaz sigue viva si está dentro del juego (o dentro del contenedor oculto gethui())
local function guiAlive(g)
    local ok, res = pcall(function()
        if not g or not g.Parent then return false end
        if g:IsDescendantOf(game) then return true end
        if gethui then
            local h = gethui()
            if h and (g:IsDescendantOf(h) or g.Parent == h) then return true end
        end
        return false
    end)
    return ok and res == true
end

local function anyAlive(guis)
    for _, g in ipairs(guis or {}) do
        if guiAlive(g) then return true end
    end
    return false
end

-- Busca una "huella": una variable global o una interfaz con ese nombre exacto.
-- Devuelve (lista de instancias, ¿existe como global?)
local function findSig(sig)
    local found, hit = {}, false
    if type(sig) ~= "string" or sig == "" then return found, false end
    pcall(function() hit = env[sig] ~= nil or rawget(_G, sig) ~= nil end)
    for _, c in ipairs(getContainers()) do
        pcall(function()
            for _, d in ipairs(c:GetChildren()) do
                if d.Name == sig then table.insert(found, d) end
            end
        end)
    end
    return found, hit
end

-- Detección de autoejecución externa: ¿el executor ya lanzó este script?
local function normName(x) return (tostring(x):lower():gsub("[^%w]", "")) end

local function detectExternal(s)
    if cfg.detectExternal == false then return nil end
    local found = {}
    local seen = {}
    local why
    local sigFound, globalHit = findSig(s.sig)
    for _, d in ipairs(sigFound) do
        if d:IsA("ScreenGui") then found[#found + 1] = d; seen[d] = true end
    end
    if #sigFound > 0 then why = "sig:" .. tostring(s.sig) .. " (" .. sigFound[1].ClassName .. ")"
    elseif globalHit then why = "global:" .. tostring(s.sig) end
    local norm = normName(s.name)
    if #norm >= 4 then -- nombre idéntico, mínimo 4 letras para evitar falsos positivos
        for _, c in ipairs(getContainers()) do
            pcall(function()
                for _, d in ipairs(c:GetChildren()) do
                    if d:IsA("ScreenGui") and not seen[d] and d.Name ~= "MultiLoaderUI" and d.Name ~= "MLOverlay" and d.Name ~= "MLCrosshair" and d.Name ~= "MLHud"
                        and normName(d.Name) == norm then
                        found[#found + 1] = d; seen[d] = true
                        why = why or ("gui:" .. d.Name)
                    end
                end
            end)
        end
    end
    if #found > 0 or globalHit or #sigFound > 0 then return found, why end
    return nil
end

-- Elimina interfaces de versiones antiguas que hayan quedado
for _, c in ipairs(getContainers()) do
    pcall(function()
        for _, d in ipairs(c:GetChildren()) do
            if d.Name == "MultiLoaderUI" then d:Destroy() end
        end
    end)
end

---------------------------------------------------------------------
-- Conexiones de servicios (sobreviven al cierre de la ventana)
---------------------------------------------------------------------
local svc = {}
local function svcConnect(signal, fn)
    local c = signal:Connect(fn)
    table.insert(svc, c)
    return c
end

---------------------------------------------------------------------
-- Persistencia tras teletransportes (autoejecución interna)
---------------------------------------------------------------------
local function findSelf()
    if cfg.selfPath and isfile and readfile then
        local ok, ex = pcall(isfile, cfg.selfPath)
        if ok and ex then return cfg.selfPath end
        if ok and not ex then
            -- el archivo se movió o se renombró: se limpia el valor obsoleto
            cfg.selfPath = nil
            saveConfig()
        end
    end
    if not (listfiles and readfile) then return nil end
    local dirs = { "autoexec", "Autoexec", "autoexecute", "Autoexecute", "scripts", "MultiLoader", "" }
    for _, d in ipairs(dirs) do
        local ok, files = pcall(listfiles, d)
        if ok and type(files) == "table" then
            for i, p in ipairs(files) do
                if i > 250 then break end
                local low = tostring(p):lower()
                if low:match("%.lua$") or low:match("%.txt$") then
                    local okR, content = pcall(readfile, p)
                    if okR and type(content) == "string" and #content < 600000
                        and content:find(MARKER, 1, true) then
                        cfg.selfPath = p
                        saveConfig()
                        return p
                    end
                end
            end
        end
    end
end

local queued = false
local function persistLoader()
    if not cfg.persist or queued then return end
    local q = lookup("queue_on_teleport")
    if type(q) ~= "function" then return end
    local path = findSelf()
    if not path then return end
    -- Si el loader ya está en autoexec, el executor lo vuelve a lanzar solo
    local low = path:lower():gsub("\\", "/")
    if low:match("^autoexec") or low:find("/autoexec", 1, true) then return end
    local ok = pcall(q, ("loadstring(readfile(%q))()"):format(path))
    if ok then
        queued = true
        log("info", "e.persist_ok")
    end
end

---------------------------------------------------------------------
-- Ejecución con reintentos
---------------------------------------------------------------------
local function waitReady()
    if not cfg.waitChar then return end
    local t0 = os.clock()
    while os.clock() - t0 < 10 do
        local ch = LP.Character
        if ch and ch:FindFirstChild("HumanoidRootPart") and LP:FindFirstChildOfClass("PlayerGui") then return end
        task.wait(0.25)
    end
    log("warn", "e.char_slow")
end

local function runPre(s)
    if not s.pre or s.pre == "" then return end
    local pf, perr = loadstring(s.pre, "=pre_" .. s.name)
    if not pf then
        return log("error", "e.pre_invalid", s.name, firstLine(perr))
    end
    local ok, e = pcall(pf)
    if not ok then log("error", "e.pre_err", s.name, firstLine(e)) end
end

-- Devuelve true si arrancó, false si falló, nil si se omitió
local function runScript(s, force)
    local k = game.PlaceId .. ":" .. s.name
    local st = state[k]
    local ss = sstat(s.name)

    -- Fusible: un script que falló varias veces seguidas se omite hasta probarlo a mano
    if force then
        ss.streak = 0
    elseif cfg.fuse.enabled and (ss.streak or 0) >= cfg.fuse.max and os.time() - (ss.tf or 0) < cfg.fuse.hours * 3600 then
        log("warn", "e.fuse_skip", s.name, ss.streak)
        return nil
    end

    if st and not force then
        if st.status == "running" and os.time() - st.t < 90 then
            log("info", "e.skip_running", s.name)
            return nil
        end
        if st.status == "ok" and (anyAlive(st.guis) or (st.unverified and os.time() - st.t < 30)
            or (st.external and #(st.guis or {}) == 0 and os.time() - st.t < 120)) then
            log("info", "e.skip_active", s.name)
            return nil
        end
    end

    -- Si el executor ya lo lanzó por autoejecución (típico tras teletransportarse), no se duplica
    if not force then
        local recentFail = (ss.streak or 0) > 0 and os.time() - (ss.tf or 0) < 600
        local ext, why = detectExternal(s)
        if ext and recentFail then
            log("warn", "e.external_fail", s.name) -- si falló hace poco, no se confía en una GUI parecida
        elseif ext then
            state[k] = { status = "ok", t = os.time(), guis = ext, external = true }
            log("info", "e.external", s.name)
            log("info", "e.external_why", s.name, tostring(why))
            return nil
        end
    end

    state[k] = { status = "running", t = os.time() }
    runPre(s) -- una sola vez: los reintentos no deben repetir los efectos del código previo
    stats.runs = stats.runs + 1

    -- Espera por condición: hasta que exista la interfaz o variable global indicada (en vez de un delay fijo)
    if type(s.waitFor) == "string" and s.waitFor ~= "" then
        local t0, shown = os.clock(), false
        local g, hit = findSig(s.waitFor)
        while alive() and #g == 0 and not hit and os.clock() - t0 < LIM.WAITFOR_MAX do
            if not shown then shown = true; log("info", "e.waitfor", s.name, s.waitFor) end
            task.wait(0.5)
            g, hit = findSig(s.waitFor)
        end
        if alive() and #g == 0 and not hit then log("warn", "e.waitfor_to", s.name, s.waitFor) end
    end

    local src, noCache
    for attempt = 1, MAX_RUN_TRIES do
        if not alive() then break end

        if not src then
            src, noCache = download(s)
            if src and cfg.compat then preflight(src, s.name) end
        end
        if not src then
            log("error", isUrl(s.url) and "e.cancel_dl" or "e.cancel_file", s.name)
            break
        end

        local fn, err = loadstring(src, "=" .. s.name)
        if not fn then
            log("error", "e.syntax", s.name, firstLine(err))
            break
        end

        local before = snapshot()
        state.__last = { name = s.name, t = os.clock() }
        local finished, success, runErr, late = false, false, nil, false
        task.spawn(function()
            local ok, e = xpcall(fn, function(m)
                pcall(function() logRaw(debug.traceback(tostring(m), 2)) end)
                return tostring(m)
            end)
            success, runErr, finished = ok, e, true
            if not ok and late then
                log("warn", "e.run_late", s.name, firstLine(e), explain(e))
            end
        end)

        local t0 = os.clock()
        while not finished and os.clock() - t0 < GRACE do task.wait(0.25) end
        late = true

        if finished and not success then
            stats.retries = stats.retries + 1
            log("error", "e.run_err", s.name, attempt, MAX_RUN_TRIES, firstLine(runErr), explain(runErr))
            local lowE = tostring(runErr):lower()
            if lowE:find("out of bounds", 1, true) or lowE:find("buffer", 1, true) then src = nil; noCache = true end
        else
            local started, guis = true, {}
            if s.verify ~= false then
                started = false
                local t1 = os.clock()
                while os.clock() - t1 < CHECK_TIMEOUT do
                    guis = newGuis(before)
                    if #guis > 0 then started = true break end
                    task.wait(0.5)
                end
            end
            if started then
                state[k] = { status = "ok", t = os.time(), guis = guis, unverified = (s.verify == false) }
                if not noCache then saveCache(s.name, src) end
                stats.ok = stats.ok + 1
                ss.ok, ss.streak, ss.t = (ss.ok or 0) + 1, 0, os.time()
                log("ok", "e.run_ok", s.name)
                return true
            end
            stats.retries = stats.retries + 1
            log("warn", "e.no_gui", s.name, attempt, MAX_RUN_TRIES)
        end
        task.wait(2)
    end

    if not alive() then return nil end -- se recargó el loader a mitad: no cuenta como fallo del script
    state[k] = { status = "failed", t = os.time() }
    stats.fail = stats.fail + 1
    ss.fail, ss.streak, ss.tf = (ss.fail or 0) + 1, (ss.streak or 0) + 1, os.time()
    notify("fail", log("error", "e.run_fail", s.name))
    if cfg.fuse.enabled and ss.streak == cfg.fuse.max then
        notify("limit", log("error", "e.fuse_trip", s.name, ss.streak))
    end
    return false
end

---------------------------------------------------------------------
-- Rejoin (desconexión o fallo de ejecución)
---------------------------------------------------------------------
local rejoinCtl = { active = false, cancel = false, sent = false, forceNew = false, gen = 0 }
local cdHook -- cuenta atrás en la interfaz: cdHook(visible, texto)
local teleportingUntil = 0
local lastDisconnect = -100

local guardCache

local function guardLoad()
    local g
    if isfile and readfile and isfile(GUARD_FILE) then
        local ok, d = pcall(function() return HttpService:JSONDecode(readfile(GUARD_FILE)) end)
        if ok and type(d) == "table" then g = d end
    end
    g = g or env.__ML_GUARD or { n = 0, t = 0 }
    g.n, g.t = tonumber(g.n) or 0, tonumber(g.t) or 0
    if os.time() - g.t > GUARD_WINDOW then g.n = 0 end
    if type(g.log) ~= "table" then g.log = {} end
    guardCache = g
    return g
end

local function guardSave(g)
    guardCache = g
    env.__ML_GUARD = g
    if writefile then
        pcall(function()
            if makefolder and isfolder and not isfolder(GUARD_DIR) then makefolder(GUARD_DIR) end
            writefile(GUARD_FILE, HttpService:JSONEncode(g))
        end)
    end
end

-- Guarda un evento en el registro de teletransportes (sobrevive a los saltos de servidor)
local function tpEvent(code, a, b)
    local g = guardLoad()
    table.insert(g.log, { t = os.time(), c = code, a = a, b = b })
    while #g.log > 8 do table.remove(g.log, 1) end
    guardSave(g)
end

local function teleportNow()
    local pid, jid = game.PlaceId, game.JobId
    local multi = #Players:GetPlayers() > 1
    local same = cfg.rejoin.sameServer and not rejoinCtl.forceNew
        and jid ~= "" and multi and game.PrivateServerId == ""
    local ok, err = pcall(function()
        if same then
            TeleportService:TeleportToPlaceInstance(pid, jid, LP)
        else
            TeleportService:Teleport(pid, LP)
        end
    end)
    if ok then
        rejoinCtl.sent = true
        tpEvent(same and "rj_same" or "rj_new")
        stats.rejoins = stats.rejoins + 1
        saveConfig()
        log("info", same and "e.rj_same" or "e.rj_new")
    else
        rejoinCtl.active, rejoinCtl.sent = false, false
        tpEvent("rj_fail", firstLine(err))
        log("error", "e.rj_notstart", firstLine(err))
    end
end

local function scheduleRejoin(reason, manual)
    if rejoinCtl.active then return end
    if not manual and os.clock() < (rejoinCtl.coolUntil or 0) then return end -- recién cancelado
    if not manual then
        local g = guardLoad()
        if g.n >= cfg.rejoin.maxTries then
            tpEvent("rj_limit")
            notify("limit", log("error", "e.rj_limit", g.n, GUARD_WINDOW // 60, reason))
            return
        end
    end
    rejoinCtl.active, rejoinCtl.cancel = true, false
    rejoinCtl.gen = rejoinCtl.gen + 1
    local myGen = rejoinCtl.gen
    tpEvent("rj_sched", reason)
    log("warn", "e.rj_sched", reason)

    task.spawn(function()
        local d = manual and 0 or cfg.rejoin.delay
        for i = d, 1, -1 do
            if rejoinCtl.cancel or not alive() then break end
            if cdHook then cdHook(true, T("e.rj_count", i, reason)) end
            task.wait(1)
        end
        if cdHook then cdHook(false) end
        if rejoinCtl.cancel or not alive() then
            rejoinCtl.active, rejoinCtl.sent = false, false
            rejoinCtl.coolUntil = os.clock() + LIM.CANCEL_COOLDOWN
            tpEvent("rj_cancel")
            return log("info", "e.rj_cancel")
        end
        if not manual then
            local g = guardLoad()
            g.n, g.t = g.n + 1, os.time()
            guardSave(g)
        end
        persistLoader()
        teleportNow()
        -- permite reintentar si no pasó nada (solo si no hay otro rejoin más reciente en curso)
        task.delay(LIM.REJOIN_RELEASE, function()
            if rejoinCtl.gen == myGen then rejoinCtl.active, rejoinCtl.sent = false, false end
        end)
    end)
end

local function onDisconnected(msg)
    if not alive() or not cfg.rejoin.onDisconnect then return end
    if rejoinCtl.active or os.clock() < teleportingUntil then return end
    if os.clock() - lastDisconnect < 5 then return end
    lastDisconnect = os.clock()
    msg = (msg and msg ~= "") and msg or T("e.no_msg")
    tpEvent("dc", firstLine(msg))
    notify("dc", log("error", "e.dc", firstLine(msg)))
    scheduleRejoin(T("e.reason_dc"))
end

local function watchDisconnect()
    pcall(function()
        svcConnect(GuiService.ErrorMessageChanged, function(msg)
            msg = tostring(msg or "")
            if msg ~= "" then onDisconnected(msg) end
        end)
    end)
    pcall(function()
        svcConnect(LP.OnTeleport, function()
            local mark = os.clock() + 45
            teleportingUntil = mark
            tpEvent("detected")
            persistLoader()
            -- si seguimos aquí pasado un rato, el teletransporte falló sin avisar: se libera la espera
            task.delay(LIM.TP_WINDOW, function()
                if alive() and teleportingUntil == mark then
                    teleportingUntil = 0
                    log("warn", "e.tp_timeout", LIM.TP_WINDOW)
                end
            end)
        end)
    end)
    pcall(function()
        svcConnect(TeleportService.TeleportInitFailed, function(player, _, msg)
            if player ~= LP then return end
            tpEvent("failed", firstLine(msg))
            log("warn", "e.tp_failed", firstLine(msg))
            teleportingUntil = 0
            rejoinCtl.active = false
            if rejoinCtl.sent then
                rejoinCtl.sent, rejoinCtl.forceNew = false, true
                scheduleRejoin(T("e.reason_retry"))
            end
        end)
    end)
    pcall(function()
        local nc = game:GetService("NetworkClient")
        svcConnect(nc.ChildRemoved, function()
            task.delay(2, function() onDisconnected(T("e.conn_lost")) end)
        end)
    end)
    task.spawn(function()
        local ok, overlay = pcall(function()
            return game:GetService("CoreGui"):WaitForChild("RobloxPromptGui", 15):WaitForChild("promptOverlay", 15)
        end)
        if ok and overlay then
            svcConnect(overlay.ChildAdded, function(c)
                if c.Name ~= "ErrorPrompt" then return end
                task.wait(0.3)
                local msg = ""
                pcall(function()
                    for _, d in ipairs(c:GetDescendants()) do
                        if d:IsA("TextLabel") and d.Name == "ErrorMessage" then msg = d.Text end
                    end
                end)
                onDisconnected(msg)
            end)
        end
    end)
end

---------------------------------------------------------------------
-- Motor de ejecución (lista de scripts, autoejecución, vigilante)
---------------------------------------------------------------------
local running = false
local afterAutoRun -- la interfaz lo asigna (minimizar al terminar de cargar)
local perfHook      -- el motor de rendimiento lo asigna

-- Espera cancelable: se corta en cuanto se recarga el loader
local function sleepAlive(sec)
    sec = tonumber(sec) or 0
    local t0 = os.clock()
    while alive() and os.clock() - t0 < sec do
        task.wait(math.min(0.5, math.max(0.05, sec - (os.clock() - t0))))
    end
end

local pendingRuns = {}
local runList
runList = function(list, force, ignoreEnabled, auto)
    if running then
        if auto then return log("warn", "e.busy") end
        -- una ejecución manual no se pierde si el vigilante o la autoejecución están ocupados: queda en cola
        pendingRuns[#pendingRuns + 1] = { list, force, ignoreEnabled, auto }
        return log("info", "e.busy_queued")
    end
    running = true
    task.spawn(function()
        local failed, critFail, anyOk
        pcall(function()
            waitReady()
            for _, s in ipairs(list) do
                if not alive() then break end
                if ignoreEnabled or s.enabled ~= false then
                    local ok = runScript(s, force)
                    if ok ~= false then anyOk = true end -- true o nil (ya activo / externo)
                    if ok == false and s.rejoin then critFail = true end
                    if ok == false and (s.rejoin or cfg.rejoin.onExecFail) then failed = failed or s.name end
                    sleepAlive(s.delay)
                end
            end
        end)
        running = false
        log("info", "e.run_done")
        saveConfig()
        local nextRun = table.remove(pendingRuns, 1)
        if nextRun and alive() then task.defer(runList, nextRun[1], nextRun[2], nextRun[3], nextRun[4]) end
        -- minimiza si al menos uno quedó activo y ningún script crítico (con "rejoin si falla") falló
        if auto and anyOk and not critFail and alive() and afterAutoRun then pcall(afterAutoRun) end
        if perfHook then pcall(perfHook) end
        if failed and auto and alive() then
            scheduleRejoin(T("e.reason_fail", failed))
        end
    end)
end

-- Devuelve (clave, tipo): "place" si coincide el lugar, "uni" si coincide el universo
local function currentGameKey()
    local p, u = tostring(game.PlaceId), tostring(game.GameId)
    if cfg.games[p] and p ~= "*" then return p, "place" end
    for id, g in pairs(cfg.games) do
        if id ~= "*" and g.ids then
            for _, x in ipairs(g.ids) do
                if x == p then return id, "place" end
            end
        end
    end
    if cfg.games[u] and u ~= "*" then return u, "place" end
    if cfg.byUniverse and u ~= "0" then
        for id, g in pairs(cfg.games) do
            if id ~= "*" and g.uni then
                for _, x in ipairs(g.uni) do
                    if x == u then return id, "uni" end
                end
            end
        end
    end
end

getProfileKey = function() return (currentGameKey()) end

-- Scripts globales ("*") primero y después los del juego actual
local function autoList()
    local l = {}
    local gl = cfg.games["*"]
    if gl then for _, s in ipairs(gl.scripts) do l[#l + 1] = s end end
    local k = currentGameKey()
    if k and cfg.games[k] then for _, s in ipairs(cfg.games[k].scripts) do l[#l + 1] = s end end
    return l
end

-- Vigilante: si la interfaz de un script marcado desaparece, lo vuelve a ejecutar
-- (con enfriamiento por script y aviso al agotar los intentos)
task.spawn(function()
    local tries, lastWatch, limitLogged = {}, {}, {}
    while alive() do
        task.wait(8)
        if not running then
            for _, s in ipairs(autoList()) do
                if s.vigilar and s.enabled ~= false then
                    local st = state[game.PlaceId .. ":" .. s.name]
                    if st and st.status == "ok" and st.guis and #st.guis > 0 then
                        if anyAlive(st.guis) then
                            tries[s.name], limitLogged[s.name] = 0, nil
                        elseif (tries[s.name] or 0) >= LIM.WATCH_MAX then
                            if not limitLogged[s.name] then
                                limitLogged[s.name] = true
                                notify("limit", log("error", "e.watch_limit", s.name, LIM.WATCH_MAX))
                            end
                        elseif os.clock() - (lastWatch[s.name] or -1e9) >= LIM.WATCH_COOLDOWN then
                            tries[s.name] = (tries[s.name] or 0) + 1
                            lastWatch[s.name] = os.clock()
                            log("warn", "e.watch", s.name, tries[s.name])
                            runList({ s }, true, true, false)
                            break
                        end
                    end
                end
            end
        end
    end
end)

watchDisconnect()

-- Anti-AFK: evita la expulsión por inactividad (se puede apagar en Ajustes)
pcall(function()
    local VU = game:GetService("VirtualUser")
    svcConnect(LP.Idled, function()
        if not (alive() and cfg.antiAfk) then return end
        pcall(function()
            VU:CaptureController()
            VU:ClickButton2(Vector2.new())
        end)
    end)
end)

-- Anti-AFK activo: una acción cada cierto tiempo, aunque el juego no avise de inactividad
task.spawn(function()
    local VU
    pcall(function() VU = game:GetService("VirtualUser") end)
    local last = os.clock()
    while alive() do
        task.wait(1)
        local a = cfg.afkActive
        if a.enabled and os.clock() - last >= a.every then
            last = os.clock()
            pcall(function() VU:CaptureController(); VU:ClickButton2(Vector2.new()) end)
            if a.jump then
                pcall(function()
                    local h = LP.Character and LP.Character:FindFirstChildOfClass("Humanoid")
                    if h and h.Health > 0 then h:ChangeState(Enum.HumanoidStateType.Jumping) end
                end)
            end
        end
    end
end)

---------------------------------------------------------------------
-- Métricas en vivo (FPS, ping, memoria) y tiempo de sesión
---------------------------------------------------------------------
local RunService = game:GetService("RunService")
local Lighting   = game:GetService("Lighting")
local StatsSvc   = game:GetService("Stats")
local SESSION_T0 = os.clock()
local metrics    = { fps = 0, ping = 0, mem = 0 }

local function fmtTime(sec)
    sec = math.max(0, math.floor(sec))
    return string.format("%02d:%02d:%02d", sec // 3600, (sec // 60) % 60, sec % 60)
end

do
    local frames, acc = 0, 0
    pcall(function()
        svcConnect(RunService.Heartbeat, function(dt)
            frames = frames + 1
            acc = acc + dt
            if acc >= 1 then
                metrics.fps = math.floor(frames / acc + 0.5)
                frames, acc = 0, 0
            end
        end)
    end)
    task.spawn(function()
        while alive() do
            local ok, v = pcall(function() return LP:GetNetworkPing() * 1000 end)
            if not ok or type(v) ~= "number" then
                ok, v = pcall(function() return StatsSvc.Network.ServerStatsItem["Data Ping"]:GetValue() end)
            end
            if ok and type(v) == "number" then metrics.ping = math.floor(v + 0.5) end
            pcall(function() metrics.mem = math.floor(StatsSvc:GetTotalMemoryUsageMb() + 0.5) end)
            task.wait(1)
        end
    end)
end

---------------------------------------------------------------------
-- Vigilancia de congelamiento y reinicio programado
---------------------------------------------------------------------
task.spawn(function()
    local lowSince, memSince
    while alive() do
        task.wait(5)
        local z = cfg.freeze
        if z.enabled and os.clock() - SESSION_T0 > 60 and not rejoinCtl.active and os.clock() >= teleportingUntil then
            local now = os.clock()
            if metrics.fps <= z.fps then lowSince = lowSince or now else lowSince = nil end
            if z.mem > 0 and metrics.mem >= z.mem then memSince = memSince or now else memSince = nil end
            local reason
            if lowSince and now - lowSince >= z.minutes * 60 then
                reason = T("e.reason_freeze", metrics.fps)
            elseif memSince and now - memSince >= 60 then
                reason = T("e.reason_mem", metrics.mem)
            end
            if reason then
                lowSince, memSince = nil, nil
                notify("limit", log("warn", "e.freeze", reason))
                scheduleRejoin(reason)
            end
        else
            lowSince, memSince = nil, nil
        end
    end
end)

task.spawn(function()
    while alive() do
        task.wait(30)
        local c = cfg.schedule
        if c.enabled and not rejoinCtl.active and os.clock() >= teleportingUntil
            and os.clock() >= (rejoinCtl.coolUntil or 0)
            and os.clock() - SESSION_T0 >= c.hours * 3600 then
            notify("info", log("info", "e.sched", fmtTime(os.clock() - SESSION_T0)))
            scheduleRejoin(T("e.reason_sched"), true) -- manual: no cuenta para el límite de intentos
            task.wait(120)
        end
    end
end)

---------------------------------------------------------------------
-- Rendimiento: opciones reversibles para cualquier juego
---------------------------------------------------------------------
local Perf = { on = {}, defs = {}, order = {}, store = {}, conns = {} }

local function getStore(key)
    local s = Perf.store[key]
    if not s then
        s = setmetatable({}, { __mode = "k" })
        Perf.store[key] = s
    end
    return s
end

-- Cambia una propiedad guardando el valor original para poder restaurarlo
local function setProp(store, inst, prop, value)
    local ok, cur = pcall(function() return inst[prop] end)
    if not ok then return end
    local rec = store[inst]
    if not rec then rec = {}; store[inst] = rec end
    if rec[prop] == nil then rec[prop] = cur end
    pcall(function() inst[prop] = value end)
end

local function restore(store)
    for inst, props in pairs(store) do
        if type(props) == "table" then
            for prop, v in pairs(props) do
                pcall(function() inst[prop] = v end)
            end
        end
    end
    for k in pairs(store) do store[k] = nil end
end

-- Propiedades ocultas (Technology, Decoration): solo con sethiddenproperty
local function hget(inst, prop)
    if gethiddenproperty then
        local ok, v = pcall(gethiddenproperty, inst, prop)
        if ok then return v end
    end
    local ok, v = pcall(function() return inst[prop] end)
    if ok then return v end
end

local function hset(inst, prop, value)
    if sethiddenproperty and pcall(sethiddenproperty, inst, prop, value) then return true end
    return (pcall(function() inst[prop] = value end))
end

local function hsetRec(store, inst, prop, value)
    local rec = store[inst]
    if not rec then rec = {}; store[inst] = rec end
    if rec[prop] == nil then rec[prop] = hget(inst, prop) end
    hset(inst, prop, value)
end

local function restoreHidden(store)
    for inst, props in pairs(store) do
        if type(props) == "table" then
            for prop, v in pairs(props) do
                if v ~= nil then hset(inst, prop, v) end
            end
        end
    end
    for k in pairs(store) do store[k] = nil end
end

-- Recorre descendientes cediendo el hilo cada cierto número de elementos
local wsSnap = { list = nil, t = -100 }
local function scan(fn, root)
    local list
    if root == workspace then
        -- Perf.setLevel lanza varias opciones a la vez: comparten un único recorrido por lotes
        if wsSnap.list and os.clock() - wsSnap.t < 2 then
            list = wsSnap.list
        else
            list = root:GetDescendants()
            wsSnap.list, wsSnap.t = list, os.clock()
        end
    else
        list = root:GetDescendants()
    end
    for i, d in ipairs(list) do
        pcall(fn, d)
        if i % 500 == 0 then task.wait() end
    end
end

local function charOwner(inst)
    local m = inst
    for _ = 1, 10 do
        if not m or m == workspace then return nil end
        if m:IsA("Model") and m:FindFirstChildOfClass("Humanoid") then return m end
        m = m.Parent
    end
end

local function isOtherChar(inst)
    local m = charOwner(inst)
    return m ~= nil and m ~= LP.Character
end

-- Detección de objetos decorativos (por nombre o por no tener colisión)
local DECOR = {
    "tree", "bush", "grass", "flower", "plant", "leaf", "leaves", "foliage", "boulder",
    "rock", "stone", "deco", "decor", "cloud", "mushroom", "vine", "cliff",
}
local nameMemo = setmetatable({}, { __mode = "k" })

local function nameDecorInst(inst)
    local v = nameMemo[inst]
    if v == nil then
        local n = inst.Name:lower()
        v = false
        if not n:find("rocket", 1, true) then
            for _, p in ipairs(DECOR) do
                if n:find(p, 1, true) then v = true break end
            end
        end
        nameMemo[inst] = v
    end
    return v
end

local function nameDecor(inst)
    local cur = inst
    for _ = 1, 5 do
        if not cur or cur == workspace then return false end
        if nameDecorInst(cur) then return true end
        cur = cur.Parent
    end
    return false
end

local function interactive(p)
    return p:FindFirstChildWhichIsA("ProximityPrompt") or p:FindFirstChildWhichIsA("ClickDetector")
        or p:FindFirstChildWhichIsA("BillboardGui") or p:FindFirstChildWhichIsA("SurfaceGui")
        or p:FindFirstChildWhichIsA("Humanoid")
end

local function isDecorPart(d)
    if not d:IsA("BasePart") or d:IsA("Terrain") then return false end
    local cand = nameDecor(d) or (d.Anchored and not d.CanCollide and not d.CanTouch and not d.CanQuery)
    if not cand then return false end
    if charOwner(d) then return false end
    if interactive(d) then return false end
    return true
end

local function def(key, level, d)
    d.key, d.level = key, level
    Perf.defs[key] = d
    Perf.order[#Perf.order + 1] = key
end

local function terrain() return workspace:FindFirstChildOfClass("Terrain") end

-- Errores que no son del loader (juego u otros scripts) detectados en la consola
do
    local extSeen, extCount = {}, 0
    pcall(function()
        local LogService = game:GetService("LogService")
        svcConnect(LogService.MessageOut, function(msg, mtype)
            if mtype ~= Enum.MessageType.MessageError then return end
            msg = tostring(msg)
            if msg:find("[MultiLoader]", 1, true) then return end
            local first = firstLine(msg)
            local key = first:sub(1, 120)
            if extSeen[key] or extCount >= 40 then return end
            extSeen[key] = true
            extCount = extCount + 1
            local last = state.__last
            if last and os.clock() - last.t < 20 then
                log("warn", "e.ext_after", math.floor(os.clock() - last.t), last.name, first, explain(msg))
            else
                log("warn", "e.ext", first, explain(msg))
            end
            logRaw(msg) -- traza completa para "Copiar registro"
        end)
    end)
end

---------------------------------------------------------------------
-- Información del juego, monedas y sesión de farm (pantalla sólida)
---------------------------------------------------------------------
local gameInfo = { name = nil }

-- Nombre del juego: primero el del lugar y, si se puede, el del universo
local function fetchGameName()
    if gameInfo.name or gameInfo.fetching then return end
    gameInfo.fetching = true
    task.spawn(function()
        local ok, info = pcall(function() return game:GetService("MarketplaceService"):GetProductInfo(game.PlaceId) end)
        if ok and type(info) == "table" and info.Name then gameInfo.name = tostring(info.Name) end
        local body = fetch("https://games.roblox.com/v1/games?universeIds=" .. tostring(game.GameId))
        if type(body) == "string" then
            local okJ, data = pcall(function() return HttpService:JSONDecode(body) end)
            local nm = okJ and type(data) == "table" and data.data and data.data[1] and data.data[1].name
            if type(nm) == "string" and nm ~= "" then gameInfo.name = nm end
        end
        gameInfo.fetching = false
    end)
end

-- Números: "1.23M" -> 1230000, "26,967" -> 26967
local SUFFIX = { K = 1e3, M = 1e6, B = 1e9, T = 1e12, QA = 1e15, QI = 1e18 }
local function parseNum(v)
    if type(v) == "number" then return v end
    if type(v) ~= "string" then return nil end
    local s = (v:gsub("[,%s$]", ""))
    local num, suf = s:match("^(%-?[%d%.]+)(%a*)$")
    num = tonumber(num)
    if not num then return nil end
    if suf ~= "" then
        local m = SUFFIX[suf:upper()]
        if not m then return nil end
        num = num * m
    end
    return num
end

local ABBR = { "", "K", "M", "B", "T", "Qa", "Qi" }
local function fmtNum(n)
    if type(n) ~= "number" then return "-" end
    local neg = n < 0
    n = math.abs(n)
    local s
    if n >= 1e12 then
        local i = 0
        while n >= 1000 and i < #ABBR - 1 do n = n / 1000; i = i + 1 end
        s = (string.format("%.2f", n):gsub("%.?0+$", "")) .. ABBR[i + 1]
    else
        s = tostring(math.floor(n + 0.5))
        s = (s:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", ""))
    end
    return (neg and "-" or "") .. s
end

local PALETTE = {
    Color3.fromRGB(125, 211, 252), Color3.fromRGB(253, 224, 71), Color3.fromRGB(196, 181, 253),
    Color3.fromRGB(134, 239, 172), Color3.fromRGB(249, 168, 212), Color3.fromRGB(253, 186, 116),
    Color3.fromRGB(165, 180, 252), Color3.fromRGB(94, 234, 212),
}

-- Rutas de objetos independientes de la cuenta: LP: (jugador), RS: (ReplicatedStorage), PG: (PlayerGui)
local ROOTS = {
    LP = function() return LP end,
    RS = function() return game:GetService("ReplicatedStorage") end,
    PG = function() return LP:FindFirstChildOfClass("PlayerGui") end,
}

local function resolvePath(p)
    local prefix, rest = p:match("^(%a+):(.*)$")
    local getter = prefix and ROOTS[prefix]
    if not getter then return nil end
    local ok, inst = pcall(getter)
    if not ok or not inst then return nil end
    for seg in rest:gmatch("[^/]+") do
        inst = inst:FindFirstChild(seg)
        if not inst then return nil end
    end
    return inst
end

local function pathOf(inst)
    local parts, cur, root = {}, inst, nil
    local rs = game:GetService("ReplicatedStorage")
    local pg = LP:FindFirstChildOfClass("PlayerGui")
    while cur and cur ~= game do
        if cur == LP then root = "LP" break end
        if cur == rs then root = "RS" break end
        if pg and cur == pg then root = "PG" break end
        if cur.Name:find("/", 1, true) then return nil end
        table.insert(parts, 1, cur.Name)
        cur = cur.Parent
    end
    if not root then return nil end
    return root .. ":" .. table.concat(parts, "/")
end

-- Clasificación estricta de monedas: se comparan palabras completas del nombre.
-- Cuentan como moneda solo los recursos con nombre de moneda; el daño es una estadística
-- aparte y el resto (xp, niveles, ajustes, contadores) se ignora.
Perf.CURRENCY_TOKENS = {
    gold = "cn.gold", golds = "cn.gold", coin = "cn.coin", coins = "cn.coin",
    gem = "cn.gem", gems = "cn.gem", cash = "cn.cash", money = "cn.cash",
    diamond = "cn.diamond", diamonds = "cn.diamond", crystal = "cn.crystal", crystals = "cn.crystal",
    shard = "cn.shard", shards = "cn.shard", emerald = "cn.emerald", emeralds = "cn.emerald",
    ruby = "cn.ruby", rubies = "cn.ruby", sapphire = "cn.sapphire", sapphires = "cn.sapphire",
    silver = "cn.silver", platinum = "cn.platinum", currency = "cn.currency", currencies = "cn.currency",
}

function Perf.tokens(name)
    local s = tostring(name or "")
    s = s:gsub("(%l)(%u)", "%1_%2")      -- goldAmount -> gold_Amount
    s = s:lower():gsub("[^%w]+", "_")
    local out = {}
    for t in s:gmatch("[^_]+") do out[#out + 1] = t end
    return out
end

-- Devuelve "currency", "damage" o nil
function Perf.currencyType(name)
    local toks = Perf.tokens(name)
    for _, t in ipairs(toks) do
        if t == "damage" then return "damage" end
    end
    for _, t in ipairs(toks) do
        if Perf.CURRENCY_TOKENS[t] then return "currency" end
    end
    return nil
end

function Perf.fallbackCurrencyEmoji(name)
    if Perf.currencyType(name) == "damage" then return "⚔️" end
    for _, t in ipairs(Perf.tokens(name)) do
        local k = Perf.CURRENCY_TOKENS[t]
        if k == "cn.gold" or k == "cn.coin" or k == "cn.cash" or k == "cn.silver" or k == "cn.platinum" then return "🪙" end
        if k == "cn.gem" or k == "cn.diamond" or k == "cn.sapphire" or k == "cn.emerald" or k == "cn.ruby" then return "💎" end
        if k == "cn.crystal" then return "🔮" end
        if k == "cn.shard" then return "💠" end
    end
    return "💰"
end

-- Nombre amigable (según el idioma); el identificador interno se muestra aparte, más pequeño
function Perf.currencyDisplayName(name)
    local toks = Perf.tokens(name)
    for _, t in ipairs(toks) do
        if t == "damage" then return T("cn.damage") end
    end
    for _, t in ipairs(toks) do
        local k = Perf.CURRENCY_TOKENS[t]
        if k then return T(k) end
    end
    return (table.concat(toks, " "):gsub("(%a)(%w*)", function(a, b) return a:upper() .. b end))
end

local function readCurrency(c)
    local inst = resolvePath(c.p)
    if not inst then return nil end
    local ok, v = pcall(function()
        if c.k == "a" then return inst:GetAttribute(c.a) end
        if c.k == "g" then return inst.Text end
        return inst.Value
    end)
    if not ok then return nil end
    return parseNum(v)
end

local Cur = { cands = {}, scanning = false, version = 0, read = readCurrency }

-- Sesión de farm: se guarda en un archivo para seguir contando al cambiar de servidor
local Farm = { key = nil, t0 = nil, base = {}, prev = {}, pend = {}, tps = 1, lastGain = nil }
local function farmFile(key) return GUARD_DIR .. "/farm_" .. ACCOUNT_ID .. "_" .. safeName(key) .. ".json" end

function Farm.save()
    if not (writefile and Farm.key) then return end
    pcall(function()
        if makefolder and isfolder and not isfolder(GUARD_DIR) then makefolder(GUARD_DIR) end
        writefile(farmFile(Farm.key), HttpService:JSONEncode({
            t0 = Farm.t0, lastT = os.time(), base = Farm.base, tps = Farm.tps, lastGain = Farm.lastGain,
        }))
    end)
end

function Farm.load(key)
    Farm.key = key
    Farm.t0, Farm.base, Farm.prev, Farm.pend, Farm.tps, Farm.lastGain = os.time(), {}, {}, {}, 1, nil
    if isfile and readfile and isfile(farmFile(key)) then
        local ok, d = pcall(function() return HttpService:JSONDecode(readfile(farmFile(key))) end)
        -- Se continúa la sesión anterior si terminó hace menos de 4 horas
        if ok and type(d) == "table" and type(d.t0) == "number" and os.time() - (tonumber(d.lastT) or 0) < 14400 then
            Farm.t0 = d.t0
            Farm.base = type(d.base) == "table" and d.base or {}
            Farm.tps = (tonumber(d.tps) or 0) + 1
            Farm.lastGain = tonumber(d.lastGain)
        end
    end
    Farm.save()
end

function Farm.reset()
    Farm.t0, Farm.base, Farm.prev, Farm.pend, Farm.tps, Farm.lastGain = os.time(), {}, {}, {}, 1, nil
    Farm.save()
end

-- Lista efectiva de monedas: la propia de esta cuenta si la activó, o la del perfil del juego
function Cur.list(g, k)
    k = k or currentGameKey()
    local ov = k and cfg.curOv[k]
    if ov then return ov end
    g.cur = g.cur or {}
    return g.cur
end

local function currentCurrencies()
    local k = currentGameKey()
    local g = k and cfg.games[k]
    if not g then return {}, tostring(game.GameId) end
    return Cur.list(g, k), k
end

-- Valores actuales, ganancia desde el inicio de la sesión y ritmo por hora
function Cur.snapshot()
    local list, key = currentCurrencies()
    if Farm.key ~= key then Farm.load(key) end
    local hours = math.max((os.time() - Farm.t0) / 3600, 1 / 3600)
    local out = {}
    for i, c in ipairs(list) do
        local kind = Perf.currencyType(c.n)
        if kind then
            local v = readCurrency(c)
            local item = {
                name = c.n, internalName = c.n, displayName = Perf.currencyDisplayName(c.n),
                value = v, icon = c.ic, emoji = c.em or Perf.fallbackCurrencyEmoji(c.n), kind = kind,
                color = PALETTE[(i - 1) % #PALETTE + 1],
            }
            if v then
                if Farm.base[c.n] == nil and os.clock() - SESSION_T0 > 8 then
                    -- La referencia se fija cuando el valor ya es estable (no justo al cargar)
                    -- Si el jugador gana tan rápido que el valor nunca se repite, tras 5 lecturas se toma
                    -- como referencia la primera lectura vista (así no se pierden las ganancias del arranque)
                    local nK, fK = c.n .. "#n", c.n .. "#0"
                    if Farm.pend[c.n] == v then
                        Farm.base[c.n] = v
                    else
                        Farm.pend[c.n] = v
                        Farm.pend[fK] = Farm.pend[fK] or v
                        Farm.pend[nK] = (Farm.pend[nK] or 0) + 1
                        if Farm.pend[nK] >= 5 then Farm.base[c.n] = Farm.pend[fK] end
                    end
                end
                local base = Farm.base[c.n]
                if base then
                    item.gain = v - base
                    item.rate = item.gain / hours
                end
                local prev = Farm.prev[c.n]
                if prev and v > prev then Farm.lastGain = os.time() end
                Farm.prev[c.n] = v
            end
            out[#out + 1] = item
        end
    end
    return out
end

-- "ok" si hubo ganancias hace poco, "slow" si hace un rato, "idle" si no hay
function Cur.farmStatus()
    local list = currentCurrencies()
    if #list == 0 then return nil end
    if not Farm.lastGain then
        if os.time() - (Farm.t0 or os.time()) < 180 then return nil end
        return "idle"
    end
    local d = os.time() - Farm.lastGain
    if d < 180 then return "ok" elseif d < 600 then return "slow" end
    return "idle"
end

-- Búsqueda de monedas: valores numéricos del jugador, atributos y textos de la interfaz.
-- Solo se listan recursos con nombre de moneda (y el daño total como estadística aparte).
local VALUE_CLASSES = { NumberValue = true, IntValue = true, DoubleValue = true }

local function guiName(d)
    local parent = d.Parent
    if parent then
        for _, sib in ipairs(parent:GetChildren()) do
            if sib ~= d and (sib:IsA("TextLabel") or sib:IsA("TextButton")) then
                local t = sib.Text
                if type(t) == "string" and t:match("%a") and not parseNum(t) and #t <= 24 then return t end
            end
        end
        if parent.Name ~= "" then return parent.Name end
    end
    return d.Name
end

-- Icono cercano a un texto de la interfaz (mismos contenedores, sin recorrer todo)
local function guiIcon(d)
    local function pick(scope)
        if not scope then return nil end
        local fallback
        for _, x in ipairs(scope:GetChildren()) do
            if (x:IsA("ImageLabel") or x:IsA("ImageButton")) and x.Image ~= "" and x.ImageTransparency < 1 then
                if x.Name:lower():find("icon", 1, true) then return x.Image end
                fallback = fallback or x.Image
            end
        end
        return fallback
    end
    local parent = d.Parent
    return pick(parent) or pick(parent and parent.Parent)
end

-- Busca en la interfaz del juego una imagen cuyo nombre incluya la palabra de la moneda
Perf.iconCache = {}
function Perf.iconByName(name)
    local key
    for _, t in ipairs(Perf.tokens(name)) do
        if Perf.CURRENCY_TOKENS[t] or t == "damage" then key = t break end
    end
    if not key then return nil end
    if Perf.iconCache[key] ~= nil then return Perf.iconCache[key] or nil end
    local found = false
    local pg = LP:FindFirstChildOfClass("PlayerGui")
    if pg then
        for i, x in ipairs(pg:GetDescendants()) do
            if i > 4000 then break end
            if (x:IsA("ImageLabel") or x:IsA("ImageButton")) and x.Image ~= "" and x.ImageTransparency < 1
                and x.Name:lower():find(key, 1, true)
                and not x:FindFirstAncestor("MultiLoaderUI") and not x:FindFirstAncestor("MLOverlay") and not x:FindFirstAncestor("MLCrosshair") and not x:FindFirstAncestor("MLHud") then
                found = x.Image
                break
            end
        end
    end
    Perf.iconCache[key] = found
    return found or nil
end

function Cur.scan()
    if Cur.scanning then return end
    Cur.scanning = true
    Perf.iconCache = {}
    task.spawn(function()
        local out, seen = {}, {}
        local function add(c)
            local key = c.k .. "|" .. c.p .. "|" .. (c.a or "")
            if not seen[key] and #out < 400 then
                seen[key] = true
                out[#out + 1] = c
            end
        end
        local function mine(p, onlyMine)
            return not onlyMine or p:find(LP.Name, 1, true) or p:find(tostring(LP.UserId), 1, true)
        end
        local function inspect(d, onlyMine)
            if (VALUE_CLASSES[d.ClassName] or d:IsA("StringValue")) and Perf.currencyType(d.Name) then
                local v = parseNum(d.Value)
                local p = v and pathOf(d)
                if p and mine(p, onlyMine) then
                    add({ n = d.Name, k = "v", p = p, val = v, ic = Perf.iconByName(d.Name), em = Perf.fallbackCurrencyEmoji(d.Name) })
                end
            end
            for name, val in pairs(d:GetAttributes()) do
                if type(val) == "number" and Perf.currencyType(name) then
                    local p = pathOf(d)
                    if p and mine(p, onlyMine) then
                        add({ n = name, k = "a", p = p, a = name, val = val, ic = Perf.iconByName(name), em = Perf.fallbackCurrencyEmoji(name) })
                    end
                end
            end
        end
        local function walk(root, onlyMine)
            pcall(inspect, root, onlyMine)
            for i, d in ipairs(root:GetDescendants()) do
                pcall(inspect, d, onlyMine)
                if i % 300 == 0 then task.wait() end
            end
        end
        walk(LP, false)
        walk(game:GetService("ReplicatedStorage"), true)

        local pg = LP:FindFirstChildOfClass("PlayerGui")
        if pg then
            local guis = 0
            for i, d in ipairs(pg:GetDescendants()) do
                pcall(function()
                    if guis < 80 and (d:IsA("TextLabel") or d:IsA("TextButton"))
                        and not d:FindFirstAncestor("MultiLoaderUI") and not d:FindFirstAncestor("MLOverlay") and not d:FindFirstAncestor("MLCrosshair") and not d:FindFirstAncestor("MLHud") then
                        local txt = d.Text
                        if type(txt) == "string" and #txt <= 20 and txt:match("^[%s$]*%d[%d,%.]*%s*%a?%a?%s*$") then
                            local v = parseNum(txt)
                            local p = pathOf(d)
                            local name = guiName(d)
                            if v and p and Perf.currencyType(name) then
                                guis = guis + 1
                                add({ n = name, k = "g", p = p, val = v, ic = guiIcon(d) or Perf.iconByName(name), em = Perf.fallbackCurrencyEmoji(name) })
                            end
                        end
                    end
                end)
                if i % 300 == 0 then task.wait() end
            end
        end

        local order = { v = 1, a = 2, g = 3 }
        table.sort(out, function(x, y)
            if order[x.k] ~= order[y.k] then return order[x.k] < order[y.k] end
            return x.n:lower() < y.n:lower()
        end)
        Cur.cands = out
        Cur.version = Cur.version + 1
        Cur.scanning = false
        if #out > 0 then log("ok", "cur.scan_done", #out) else log("warn", "cur.scan_none") end
    end)
end

-- Seguimiento en segundo plano: sigue contando ganancias aunque no se vea la pantalla
task.spawn(function()
    local n = 0
    while alive() do
        task.wait(5)
        n = n + 1
        pcall(Cur.snapshot)
        if n % 6 == 0 and Farm.key then Farm.save() end
    end
end)
pcall(function() svcConnect(LP.OnTeleport, function() Farm.save() end) end)

---------------------------------------------------------------------
-- Pantalla sólida: monedas, ganancias, tiempo, FPS y ping
---------------------------------------------------------------------
local overlay

local function parentGui(g)
    pcall(function()
        local pgf = lookup("protect_gui")
        if type(pgf) == "function" then pgf(g) end
    end)
    local ok = pcall(function() g.Parent = (gethui and gethui()) or game:GetService("CoreGui") end)
    if not ok or not g.Parent then g.Parent = LP:WaitForChild("PlayerGui") end
end

---------------------------------------------------------------------
-- Autoclicker interno y mira personalizada
---------------------------------------------------------------------
local Click, Cross, Extra = { acc = 0, cb = {} }, {}, {}
pcall(function() Click.vim = game:GetService("VirtualInputManager") end)

function Click.pos()
    local c = cfg.clicker
    if c.mode == "center" then
        local cam = workspace.CurrentCamera
        local vs = cam and cam.ViewportSize or Vector2.new(0, 0)
        return vs.X / 2, vs.Y / 2
    elseif c.mode == "fixed" and c.x and c.y then
        return c.x, c.y
    elseif c.mode == "points" and #c.points > 0 then
        Click.pidx = (Click.pidx or 0) % #c.points + 1 -- cada clic va al siguiente punto
        local pt = c.points[Click.pidx]
        return pt.x, pt.y
    end
    local m = UIS:GetMouseLocation()
    return m.X, m.Y
end

function Click.fire()
    Click.lastFire = os.clock() -- para distinguir los clics simulados de los del usuario
    local btn = cfg.clicker.button == 2 and 1 or 0
    if Click.vim then
        local x, y = Click.pos()
        Click.vim:SendMouseButtonEvent(x, y, btn, true, game, 0)
        Click.vim:SendMouseButtonEvent(x, y, btn, false, game, 0)
        return
    end
    local f = lookup(btn == 0 and "mouse1click" or "mouse2click")
    if type(f) == "function" then f() end
end

-- No hace clic mientras el mouse está encima de la ventana de MultiLoader o de su botón flotante
function Click.blocked()
    if not Click.uiRect then return false end
    local ok, res = pcall(function()
        local m = UIS:GetMouseLocation()
        local inset = GuiService:GetGuiInset()
        for _, o in ipairs(Click.uiRect()) do
            local p, sz = o.AbsolutePosition, o.AbsoluteSize
            for _, mp in ipairs({ m, m - inset }) do
                if mp.X >= p.X and mp.X <= p.X + sz.X and mp.Y >= p.Y and mp.Y <= p.Y + sz.Y then return true end
            end
        end
        return false
    end)
    return ok and res == true
end

function Click.toggle(v)
    local c = cfg.clicker
    if v == nil then v = not c.enabled end
    if v and not (Click.vim or lookup("mouse1click")) then
        c.enabled = false
        return log("error", "ck.no_input")
    end
    c.enabled = v
    Click.acc, Click.held = 0, false
    if v then Click.startedAt = os.clock() end
    saveConfig()
    if v then log("ok", "ck.on", c.cps) else log("info", "ck.off") end
end

svcConnect(RunService.Heartbeat, function(dt)
    local c = cfg.clicker
    if not (c.enabled and alive()) or (c.trigger == "hold" and not Click.held) then Click.acc = 0; return end
    if c.stopMin > 0 and c.trigger ~= "hold" and Click.startedAt and os.clock() - Click.startedAt > c.stopMin * 60 then
        Click.toggle(false)
        return
    end
    if c.pauseOnUi and Click.blocked() then Click.acc = 0; return end
    local interval = 1 / c.cps
    if c.humanize then interval = interval * (0.75 + math.random() * 0.5) end
    Click.acc = math.min(Click.acc + dt, 0.25)
    local n = math.min(math.floor(Click.acc / interval), 12) -- varios clics por cuadro para llegar a CPS altos
    if n > 0 then
        Click.acc = Click.acc - n * interval
        for _ = 1, n do pcall(Click.fire) end
    end
end)

svcConnect(UIS.InputBegan, function(input, gp)
    local t = input.UserInputType
    if t == Enum.UserInputType.Keyboard then
        local tgt = Click.capKey
        if tgt then -- capturando una tecla desde Ajustes
            Click.capKey = nil
            local name = input.KeyCode.Name
            if tgt == "clicker" then cfg.clicker.key = name
            elseif tgt == "uiKey" then cfg.uiKey = name
            elseif tgt == "akKey" then cfg.autokey.key = name
            else cfg.autokey.toggleKey = name end
            saveConfig()
            log("info", "ck.key_set", name)
            local cb = Click.cb[tgt]
            if cb then pcall(cb) end
            return
        end
        if gp then return end
        local name = input.KeyCode.Name
        if name == cfg.clicker.key then
            if cfg.clicker.trigger == "hold" then Click.held = cfg.clicker.enabled else Click.toggle() end
        end
        if name == cfg.autokey.toggleKey then Extra.toggleKey() end
    elseif t == Enum.UserInputType.MouseButton1 then
        if os.clock() - (Click.lastFire or 0) < 0.06 then return end -- clic simulado por el propio autoclicker
        if cfg.crosshair.pulse and not gp then Cross.pulse() end
        if Click.capPos and not gp then
            local mode = Click.capPos
            Click.capPos = false
            local m = UIS:GetMouseLocation()
            local x, y = math.floor(m.X), math.floor(m.Y)
            if mode == "add" then
                local pts = cfg.clicker.points
                if #pts < 8 then
                    pts[#pts + 1] = { x = x, y = y }
                    cfg.clicker.mode = "points"
                    log("ok", "ck.pt_add", #pts, x, y)
                end
            else
                cfg.clicker.x, cfg.clicker.y, cfg.clicker.mode = x, y, "fixed"
                log("ok", "ck.pt_set", x, y)
            end
            saveConfig()
            if Click.onPoint then pcall(Click.onPoint) end
        end
    elseif t == Enum.UserInputType.MouseButton2 then
        Extra.rmbDown(gp)
    end
end)

svcConnect(UIS.InputEnded, function(input)
    if input.UserInputType == Enum.UserInputType.Keyboard and input.KeyCode.Name == cfg.clicker.key then
        Click.held = false
    elseif input.UserInputType == Enum.UserInputType.MouseButton2 then
        Extra.rmbUp()
    end
end)

-- Mira: se dibuja con Frames en una pantalla propia (no bloquea los clics)
function Cross.color()
    local h = cfg.crosshair.color:match("^#(%x%x%x%x%x%x)$") or "00FF66"
    return Color3.fromRGB(tonumber(h:sub(1, 2), 16), tonumber(h:sub(3, 4), 16), tonumber(h:sub(5, 6), 16))
end

function Cross.ensure()
    if Cross.gui and Cross.gui.Parent then return Cross.gui end
    local g = Instance.new("ScreenGui")
    g.Name, g.ResetOnSpawn, g.IgnoreGuiInset, g.DisplayOrder = "MLCrosshair", false, true, 9998
    g.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
    parentGui(g)
    Cross.gui = g
    return g
end

function Cross.render()
    local c = cfg.crosshair
    if not c.enabled and not Cross.gui then return end
    local g = Cross.ensure()
    for _, ch in ipairs(g:GetChildren()) do ch:Destroy() end
    g.Enabled = c.enabled
    if not c.enabled then return end
    local col, tr = Cross.color(), 1 - c.opacity / 100
    local root = Instance.new("Frame")
    root.Name, root.AnchorPoint, root.Position = "Root", Vector2.new(0.5, 0.5), UDim2.new(0.5, c.ox, 0.5, c.oy)
    root.Size, root.BackgroundTransparency, root.Active, root.Parent = UDim2.fromOffset(0, 0), 1, false, g

    local us = Instance.new("UIScale")
    us.Parent, Cross.scale = root, us

    local function bar(w, h, x, y, round, rot)
        local f = Instance.new("Frame")
        if rot then f.Rotation = rot end
        f.AnchorPoint, f.Position, f.Size = Vector2.new(0.5, 0.5), UDim2.fromOffset(x, y), UDim2.fromOffset(w, h)
        f.BackgroundColor3, f.BackgroundTransparency, f.BorderSizePixel, f.Active = col, tr, 0, false
        f.Parent = root
        if c.outline then
            local st = Instance.new("UIStroke")
            st.Thickness, st.Color, st.Transparency, st.Parent = 1, Color3.new(0, 0, 0), tr, f
        end
        if round then
            local u = Instance.new("UICorner")
            u.CornerRadius, u.Parent = UDim.new(1, 0), f
        end
    end

    local t, L, gp, d, style = c.thickness, c.size, c.gap, c.dotSize, c.style
    if style == "cross" or style == "crossdot" then
        bar(t, L, 0, -(gp + L / 2)); bar(t, L, 0, gp + L / 2)
        bar(L, t, -(gp + L / 2), 0); bar(L, t, gp + L / 2, 0)
    elseif style == "tshape" then
        bar(t, L, 0, gp + L / 2)
        bar(L, t, -(gp + L / 2), 0); bar(L, t, gp + L / 2, 0)
    elseif style == "x" then
        local o = (gp + L / 2) * 0.7071
        bar(t, L, o, -o, false, 45); bar(t, L, -o, o, false, 45)
        bar(t, L, -o, -o, false, -45); bar(t, L, o, o, false, -45)
    elseif style == "circle" or style == "square" then
        local r = L + gp
        local ring = Instance.new("Frame")
        ring.AnchorPoint, ring.Position, ring.Size = Vector2.new(0.5, 0.5), UDim2.fromOffset(0, 0), UDim2.fromOffset(r * 2, r * 2)
        ring.BackgroundTransparency, ring.BorderSizePixel, ring.Active, ring.Parent = 1, 0, false, root
        if style == "circle" then
            local u = Instance.new("UICorner")
            u.CornerRadius, u.Parent = UDim.new(1, 0), ring
        end
        local st = Instance.new("UIStroke")
        st.Thickness, st.Color, st.Transparency, st.Parent = t, col, tr, ring
    end
    if style == "dot" then bar(math.max(d, 2), math.max(d, 2), 0, 0, true)
    elseif (style == "crossdot" or style == "circle" or style == "square" or style == "x") and d > 0 then bar(d, d, 0, 0, true) end
end

function Cross.pulse()
    local sc = Cross.scale
    if not (sc and sc.Parent) then return end
    if os.clock() - (Cross.lastPulse or 0) < 0.12 then return end
    Cross.lastPulse = os.clock()
    sc.Scale = 1.45
    TweenService:Create(sc, TweenInfo.new(0.14, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Scale = 1 }):Play()
end

function Cross.destroy()
    if Cross.cursorHidden then pcall(function() UIS.MouseIconEnabled = true end); Cross.cursorHidden = false end
    if Cross.gui then pcall(function() Cross.gui:Destroy() end); Cross.gui = nil end
end

task.spawn(function()
    if cfg.crosshair.enabled then pcall(Cross.render) end
    while alive() do
        task.wait(0.25)
        local c = cfg.crosshair
        local g = Cross.gui
        if g and g.Parent then
            local show = c.enabled and (not c.lockedOnly or UIS.MouseBehavior == Enum.MouseBehavior.LockCenter)
            if g.Enabled ~= show then g.Enabled = show end
        end
        if c.enabled and c.hideCursor then
            if UIS.MouseIconEnabled then UIS.MouseIconEnabled = false; Cross.cursorHidden = true end
        elseif Cross.cursorHidden then
            UIS.MouseIconEnabled = true; Cross.cursorHidden = false
        end
    end
end)

-- Tecla automática: repite una tecla (por ejemplo E para recoger o interactuar)
function Extra.press(name)
    local kc = Enum.KeyCode[name]
    if not (Click.vim and kc) then return end
    Click.vim:SendKeyEvent(true, kc, false, game)
    task.wait()
    Click.vim:SendKeyEvent(false, kc, false, game)
end

function Extra.toggleKey(v)
    local a = cfg.autokey
    if v == nil then v = not a.enabled end
    if v and not Click.vim then
        a.enabled = false
        return log("error", "ck.no_input")
    end
    a.enabled = v
    saveConfig()
    if v then log("ok", "ak.on", a.key, a.ms) else log("info", "ak.off") end
end

task.spawn(function()
    local last = 0
    while alive() do
        task.wait(cfg.autokey.enabled and 0.03 or 0.5) -- apagada, casi no consume
        local a = cfg.autokey
        if a.enabled and os.clock() - last >= a.ms / 1000 then
            last = os.clock()
            pcall(Extra.press, a.key)
        end
    end
end)

-- Campo de visión: se mantiene aunque el juego lo cambie; al apagarlo se restaura el original
svcConnect(RunService.RenderStepped, function()
    local c = cfg.camera
    if not c.enabled and Extra.fovOrig == nil then return end
    local cam = workspace.CurrentCamera
    if not cam then return end
    if c.enabled then
        if Extra.fovOrig == nil then Extra.fovOrig = cam.FieldOfView end
        if cam.FieldOfView ~= c.fov then cam.FieldOfView = c.fov end
    elseif Extra.fovOrig then
        cam.FieldOfView = Extra.fovOrig
        Extra.fovOrig = nil
    end
end)

-- HUD de estado en una esquina (útil con muchas cuentas abiertas)
function Extra.hudBuild()
    if Extra.hudGui and Extra.hudGui.Parent then return end
    local g = Instance.new("ScreenGui")
    g.Name, g.ResetOnSpawn, g.IgnoreGuiInset, g.DisplayOrder = "MLHud", false, true, 99999
    g.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
    parentGui(g)
    local f = Instance.new("Frame")
    f.Name, f.AutomaticSize, f.BorderSizePixel, f.BackgroundColor3, f.Active = "Box", Enum.AutomaticSize.XY, 0, Color3.new(0, 0, 0), false
    f.Parent = g
    local u = Instance.new("UICorner")
    u.CornerRadius, u.Parent = UDim.new(0, 8), f
    local pad = Instance.new("UIPadding")
    pad.PaddingTop, pad.PaddingBottom, pad.PaddingLeft, pad.PaddingRight = UDim.new(0, 6), UDim.new(0, 6), UDim.new(0, 8), UDim.new(0, 8)
    pad.Parent = f
    local l = Instance.new("TextLabel")
    l.Name, l.BackgroundTransparency, l.AutomaticSize, l.Font = "Txt", 1, Enum.AutomaticSize.XY, Enum.Font.GothamMedium
    l.TextSize, l.TextColor3, l.TextXAlignment, l.Text = 12, Color3.new(1, 1, 1), Enum.TextXAlignment.Left, ""
    l.Parent = f
    Extra.hudGui, Extra.hudBox, Extra.hudTxt = g, f, l
end

function Extra.destroy()
    Extra.restoreMove()
    if Extra.hudGui then pcall(function() Extra.hudGui:Destroy() end); Extra.hudGui = nil end
    if Extra.fovOrig and workspace.CurrentCamera then
        pcall(function() workspace.CurrentCamera.FieldOfView = Extra.fovOrig end)
        Extra.fovOrig = nil
    end
end

task.spawn(function()
    while alive() do
        task.wait(0.5)
        local c = cfg.hud
        if c.enabled then
            pcall(function()
                Extra.hudBuild()
                local right, bottom = c.corner == "tr" or c.corner == "br", c.corner == "bl" or c.corner == "br"
                local f = Extra.hudBox
                f.AnchorPoint = Vector2.new(right and 1 or 0, bottom and 1 or 0)
                f.Position = UDim2.new(right and 1 or 0, right and -8 or 8, bottom and 1 or 0, bottom and -8 or 44)
                f.BackgroundTransparency = 1 - (c.opacity / 100) * 0.75
                local lines = {
                    string.format("FPS %d | Ping %d ms | %d MB", metrics.fps, metrics.ping, metrics.mem),
                    fmtTime(os.clock() - SESSION_T0),
                }
                if cfg.clicker.enabled then
                    lines[#lines + 1] = string.format("Click %d CPS%s", cfg.clicker.cps,
                        (cfg.clicker.trigger == "hold" and not Click.held) and " (hold)" or "")
                end
                if cfg.autokey.enabled then
                    lines[#lines + 1] = string.format("Key %s / %d ms", cfg.autokey.key, cfg.autokey.ms)
                end
                Extra.hudTxt.Text = table.concat(lines, "\n")
            end)
        elseif Extra.hudGui then
            pcall(function() Extra.hudGui:Destroy() end)
            Extra.hudGui, Extra.hudBox, Extra.hudTxt = nil, nil, nil
        end
    end
end)

-- Meta de monedas: avisa (y opcionalmente detiene clics y teclas) cuando una moneda llega al valor
function Extra.parseAmount(str)
    local t = tostring(str):lower():gsub("[,%s]", "")
    local num, suf = t:match("^([%d%.]+)([kmbt]?)$")
    num = tonumber(num)
    if not num then return nil end
    local mult = { k = 1e3, m = 1e6, b = 1e9, t = 1e12 }
    return num * (mult[suf] or 1)
end

task.spawn(function()
    local hit = false
    while alive() do
        task.wait(15)
        local g = cfg.goal
        if g.enabled and g.currency ~= "" and g.target > 0 then
            local ok, items = pcall(Cur.snapshot)
            if ok and type(items) == "table" then
                local want = g.currency:lower()
                for _, it in ipairs(items) do
                    if it.value and (tostring(it.internalName):lower() == want or tostring(it.displayName):lower() == want) then
                        if it.value >= g.target then
                            if not hit then
                                hit = true
                                notify("info", log("ok", "gl.hit", tostring(it.displayName), fmtNum(it.value), fmtNum(g.target)))
                                if g.stop then
                                    if cfg.clicker.enabled then Click.toggle(false) end
                                    if cfg.autokey.enabled then Extra.toggleKey(false) end
                                end
                            end
                        else
                            hit = false -- si baja, vuelve a avisar al alcanzarla de nuevo
                        end
                        break
                    end
                end
            end
        else
            hit = false
        end
    end
end)

-- Movimiento: velocidad, salto, zoom sin límite, TP con clic derecho y posición guardada
function Extra.humanoid()
    local ch = LP.Character
    return ch and ch:FindFirstChildOfClass("Humanoid"), ch and ch:FindFirstChild("HumanoidRootPart")
end

Extra.horig, Extra.corig = {}, {}

function Extra.restoreMove()
    pcall(function()
        local ho = Extra.horig
        if ho.hum and ho.hum.Parent then
            if ho.speed ~= nil then ho.hum.WalkSpeed = ho.speed end
            if ho.jump ~= nil then
                if ho.usePower then ho.hum.JumpPower = ho.jump else ho.hum.JumpHeight = ho.jump end
            end
        end
        Extra.horig = {}
        local co = Extra.corig
        if co.max ~= nil then
            LP.CameraMaxZoomDistance, LP.CameraMinZoomDistance, LP.CameraMode = co.max, co.min, co.mode
        end
        Extra.corig = {}
    end)
end

function Extra.gameKey() return currentGameKey() or tostring(game.PlaceId) end

-- ¿Está activo el movimiento en este juego? (se consulta como máximo una vez por segundo)
function Extra.moveOn()
    local m = cfg.move
    if not m.only then return true end
    local now = os.clock()
    if now - (Extra.moveT or -9) > 1 then
        Extra.moveT = now
        Extra.moveV = m.allow[Extra.gameKey()] == true
    end
    return Extra.moveV
end

svcConnect(RunService.Heartbeat, function()
    local m = cfg.move
    local on = Extra.moveOn()
    local anyOn = on and (m.speed.enabled or m.jump.enabled or m.zoom.enabled)
    -- sin nada activo y nada que restaurar, no se hace ningún trabajo
    if not anyOn and Extra.horig.speed == nil and Extra.horig.jump == nil and Extra.corig.max == nil then return end
    pcall(function()
        local hum = Extra.humanoid()
        if hum then
            local ho = Extra.horig
            if ho.hum ~= hum then Extra.horig = { hum = hum }; ho = Extra.horig end -- personaje nuevo: valores propios
            if on and m.speed.enabled then
                if ho.speed == nil then ho.speed = hum.WalkSpeed end
                if hum.WalkSpeed ~= m.speed.value then hum.WalkSpeed = m.speed.value end
            elseif ho.speed ~= nil then
                hum.WalkSpeed = ho.speed; ho.speed = nil
            end
            if on and m.jump.enabled then
                if ho.jump == nil then
                    ho.usePower = hum.UseJumpPower
                    ho.jump = ho.usePower and hum.JumpPower or hum.JumpHeight
                end
                if hum.UseJumpPower then
                    if hum.JumpPower ~= m.jump.value then hum.JumpPower = m.jump.value end
                else
                    local h = m.jump.value * m.jump.value / (2 * workspace.Gravity)
                    if math.abs(hum.JumpHeight - h) > 0.01 then hum.JumpHeight = h end
                end
            elseif ho.jump ~= nil then
                if ho.usePower then hum.JumpPower = ho.jump else hum.JumpHeight = ho.jump end
                ho.jump = nil
            end
        end
        local co = Extra.corig
        if on and m.zoom.enabled then
            if co.max == nil then co.max, co.min, co.mode = LP.CameraMaxZoomDistance, LP.CameraMinZoomDistance, LP.CameraMode end
            if LP.CameraMaxZoomDistance ~= m.zoom.max then LP.CameraMaxZoomDistance = m.zoom.max end
            if LP.CameraMinZoomDistance ~= 0.5 then LP.CameraMinZoomDistance = 0.5 end
            if LP.CameraMode ~= Enum.CameraMode.Classic then LP.CameraMode = Enum.CameraMode.Classic end
        elseif co.max ~= nil then
            LP.CameraMaxZoomDistance, LP.CameraMinZoomDistance, LP.CameraMode = co.max, co.min, co.mode
            Extra.corig = {}
        end
    end)
end)

-- raw = true: va exactamente a esa posición; si no, se eleva un poco para no quedar dentro del suelo
function Extra.tpTo(pos, raw)
    local _, root = Extra.humanoid()
    if not root then return false end
    local target = raw and pos or (pos + Vector3.new(0, 3, 0))
    root.CFrame = CFrame.new(target) * (root.CFrame - root.CFrame.Position) -- conserva hacia dónde mira
    root.AssemblyLinearVelocity = Vector3.zero
    return true
end

function Extra.mouseHit()
    local cam = workspace.CurrentCamera
    if not cam then return nil end
    local m = UIS:GetMouseLocation()
    local ray = cam:ViewportPointToRay(m.X, m.Y)
    local params = RaycastParams.new()
    params.FilterType = Enum.RaycastFilterType.Exclude
    params.FilterDescendantsInstances = { LP.Character }
    local res = workspace:Raycast(ray.Origin, ray.Direction * 5000, params)
    return res and (res.Position + res.Normal * 2) or nil
end

-- Un "toque" del clic derecho (rápido y sin mover el mouse) teletransporta; mantenerlo sigue girando la cámara
function Extra.rmbDown(gp)
    if gp or os.clock() - (Click.lastFire or 0) < 0.06 then Extra.rmb = nil; return end
    Extra.rmb = { t = os.clock(), p = UIS:GetMouseLocation() }
end

function Extra.rmbUp()
    local d, tp = Extra.rmb, cfg.move.tp
    Extra.rmb = nil
    if not (d and tp.enabled and Extra.moveOn()) then return end
    if tp.mode == "ctrl" then
        if not (UIS:IsKeyDown(Enum.KeyCode.LeftControl) or UIS:IsKeyDown(Enum.KeyCode.RightControl)) then return end
    elseif os.clock() - d.t > 0.25 or (UIS:GetMouseLocation() - d.p).Magnitude > 6 then
        return
    end
    local pos = Extra.mouseHit()
    if pos then Extra.tpTo(pos) end
end

function Extra.savePos()
    local _, root = Extra.humanoid()
    if not root then return log("warn", "mv.none") end
    local p = root.Position
    cfg.move.pos[tostring(game.PlaceId)] = { x = p.X, y = p.Y, z = p.Z }
    saveConfig()
    log("ok", "mv.saved")
    return true
end

function Extra.goPos()
    if not Extra.moveOn() then return log("warn", "mv.off") end
    local sp = cfg.move.pos[tostring(game.PlaceId)]
    if not (sp and Extra.tpTo(Vector3.new(sp.x, sp.y, sp.z), true)) then return log("warn", "mv.none") end
    log("ok", "mv.went")
    return true
end

-- Al reaparecer, vuelve al punto guardado (útil para seguir farmeando en el mismo sitio)
svcConnect(LP.CharacterAdded, function(ch)
    if not (cfg.move.back and Extra.moveOn() and cfg.move.pos[tostring(game.PlaceId)]) then return end
    task.spawn(function()
        ch:WaitForChild("HumanoidRootPart", 10)
        task.wait(1.5) -- deja que el juego termine de colocar al personaje
        if alive() and LP.Character == ch then Extra.goPos() end
    end)
end)

local function ovColors()
    if cfg.perfWhite then
        return Color3.new(1, 1, 1), Color3.fromRGB(20, 20, 28), Color3.fromRGB(110, 110, 130),
            Color3.fromRGB(240, 240, 246), Color3.fromRGB(210, 210, 222)
    end
    return Color3.new(0, 0, 0), Color3.fromRGB(240, 240, 250), Color3.fromRGB(130, 130, 150),
        Color3.fromRGB(20, 20, 28), Color3.fromRGB(48, 48, 62)
end

local function ovNew(class, props)
    local o = Instance.new(class)
    local parent = props.Parent
    props.Parent = nil
    for k, v in pairs(props) do o[k] = v end
    o.Parent = parent
    return o
end

local function ovText(parent, props)
    props.BackgroundTransparency = 1
    props.TextXAlignment = props.TextXAlignment or Enum.TextXAlignment.Center
    props.Parent = parent
    return ovNew("TextLabel", props)
end

-- Un icono solo se usa si es un recurso de imagen válido; si no, se usa el emoji
local function validIcon(s)
    s = tostring(s or "")
    return s:match("^rbxasset") ~= nil or s:match("^https?://") ~= nil
end

local function buildCards(o, items)
    for _, c in ipairs(o.cards:GetChildren()) do
        if c:IsA("Frame") then c:Destroy() end
    end
    o.refs = {}
    local _, fg, dim, cardBg, cardStroke = ovColors()
    for i, it in ipairs(items) do
        local card = ovNew("Frame", { Size = UDim2.fromOffset(190, 76), BackgroundColor3 = cardBg, BorderSizePixel = 0, LayoutOrder = i, Parent = o.cards })
        ovNew("UICorner", { CornerRadius = UDim.new(0, 10), Parent = card })
        ovNew("UIStroke", { Color = cardStroke, Thickness = 1, Parent = card })
        if validIcon(it.icon) then
            ovNew("ImageLabel", { Position = UDim2.fromOffset(10, 19), Size = UDim2.fromOffset(38, 38), BackgroundTransparency = 1, Image = it.icon, ScaleType = Enum.ScaleType.Fit, Parent = card })
        else
            local dot = ovNew("Frame", { Position = UDim2.fromOffset(10, 19), Size = UDim2.fromOffset(38, 38), BackgroundColor3 = it.color, BackgroundTransparency = 0.8, BorderSizePixel = 0, Parent = card })
            ovNew("UICorner", { CornerRadius = UDim.new(1, 0), Parent = dot })
            ovText(dot, { Size = UDim2.fromScale(1, 1), Text = it.emoji or Perf.fallbackCurrencyEmoji(it.name), Font = Enum.Font.GothamBold, TextSize = 20, TextColor3 = it.color })
        end
        local value = ovText(card, { Position = UDim2.fromOffset(56, 5), Size = UDim2.fromOffset(126, 22), Font = Enum.Font.GothamBold, TextSize = 17, TextColor3 = it.color, TextXAlignment = Enum.TextXAlignment.Left, TextTruncate = Enum.TextTruncate.AtEnd, Text = "-" })
        ovText(card, { Position = UDim2.fromOffset(56, 29), Size = UDim2.fromOffset(126, 17), Font = Enum.Font.GothamMedium, TextSize = 12, TextColor3 = fg, TextXAlignment = Enum.TextXAlignment.Left, TextTruncate = Enum.TextTruncate.AtEnd, Text = it.displayName or Perf.currencyDisplayName(it.name) })
        ovText(card, { Position = UDim2.fromOffset(56, 46), Size = UDim2.fromOffset(126, 12), Font = Enum.Font.Gotham, TextSize = 9, TextColor3 = dim, TextXAlignment = Enum.TextXAlignment.Left, TextTruncate = Enum.TextTruncate.AtEnd, Text = it.internalName or it.name })
        local gain = ovText(card, { Position = UDim2.fromOffset(56, 59), Size = UDim2.fromOffset(126, 12), Font = Enum.Font.Gotham, TextSize = 9, TextColor3 = dim, TextXAlignment = Enum.TextXAlignment.Left, TextTruncate = Enum.TextTruncate.AtEnd, Text = "" })
        o.refs[i] = { value = value, gain = gain }
    end
end

local function updateOverlay(o, items)
    local bg, fg, dim = ovColors()
    local showPanel = o.cover.Visible and cfg.ovInfo
    -- El botón flotante solo existe mientras la pantalla sólida esté activada en el menú
    o.toggle.Visible = Perf.on.blackscreen == true
    o.toggle.Text = o.cover.Visible and T("ov.show_game") or T("ov.activate")
    o.panel.Visible = showPanel
    o.ind.Visible = (Perf.on.indicator == true) and not showPanel
    o.ind.TextColor3 = (o.cover.Visible and cfg.perfWhite) and Color3.new(0, 0, 0) or Color3.new(1, 1, 1)
    local afk = fmtTime(os.clock() - (Perf.afkT0 or os.clock()))
    o.ind.Text = string.format("FPS %d  |  Ping %d ms\n%s %s", metrics.fps, metrics.ping, T("pf.afk"), afk)
    if not showPanel then return end

    local sig = tostring(cfg.perfWhite) .. LANG
    for _, it in ipairs(items) do
        sig = sig .. "|" .. it.name .. "|" .. (it.displayName or "") .. (it.icon or "") .. (it.emoji or "")
    end
    if sig ~= o.sig then
        o.sig = sig
        buildCards(o, items)
    end

    o.title.Text = gameInfo.name or ("Place " .. tostring(game.PlaceId))
    o.title.TextColor3 = fg
    o.hint.Text = (#items == 0) and T("ov.nocur") or ""
    o.hint.TextColor3 = dim
    for i, it in ipairs(items) do
        local r = o.refs[i]
        if r then
            r.value.Text = it.value and fmtNum(it.value) or "-"
            if it.gain then
                local sign = it.gain >= 0 and "+" or "-"
                r.gain.Text = string.format("%s%s  (%s/h)", sign, fmtNum(math.abs(it.gain)), fmtNum(math.abs(it.rate or 0)))
                r.gain.TextColor3 = it.gain > 0 and Color3.fromRGB(110, 220, 150) or (it.gain < 0 and Color3.fromRGB(245, 105, 105) or dim)
            else
                r.gain.Text = ""
            end
        end
    end
    local fs = Cur.farmStatus()
    local farmTxt = fs and ("   " .. T("ov.farm_" .. fs)) or ""
    local playSecs = os.time() - (Farm.t0 or os.time())
    o.info.Text = string.format("%s %s   FPS %d   Ping %d ms   TP %d%s", T("ov.time"), fmtTime(playSecs), metrics.fps, metrics.ping, Farm.tps or 1, farmTxt)
    o.info.TextColor3 = fg
    o.status.Text = Perf.on.render3d and T("ov.on3d") or T("ov.on")
    o.status.TextColor3 = dim
end

local function ensureOverlay()
    if overlay and overlay.gui.Parent then return overlay end
    local bg, fg, dim = ovColors()
    local g = ovNew("ScreenGui", { Name = "MLOverlay", ResetOnSpawn = false, IgnoreGuiInset = true, DisplayOrder = 9999, ZIndexBehavior = Enum.ZIndexBehavior.Sibling })
    local cover = ovNew("Frame", { Name = "Cover", Size = UDim2.fromScale(1, 1), BorderSizePixel = 0, BackgroundColor3 = bg, Visible = false, Active = false, Parent = g })

    local panel = ovNew("Frame", {
        Name = "Panel", AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5),
        Size = UDim2.new(0.92, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1,
        Visible = false, ZIndex = 2, Parent = g,
    })
    ovNew("UISizeConstraint", { MaxSize = Vector2.new(760, 4000), Parent = panel })
    ovNew("UIListLayout", { Padding = UDim.new(0, 12), SortOrder = Enum.SortOrder.LayoutOrder, HorizontalAlignment = Enum.HorizontalAlignment.Center, Parent = panel })
    local title = ovText(panel, { Size = UDim2.new(1, 0, 0, 46), Font = Enum.Font.GothamBold, TextSize = 34, TextColor3 = fg, TextTruncate = Enum.TextTruncate.AtEnd, LayoutOrder = 1, Text = "" })
    local hint = ovText(panel, { Size = UDim2.new(1, 0, 0, 16), Font = Enum.Font.Gotham, TextSize = 12, TextColor3 = dim, LayoutOrder = 2, Text = "" })
    local cards = ovNew("Frame", { Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1, LayoutOrder = 3, Parent = panel })
    ovNew("UIGridLayout", { CellSize = UDim2.fromOffset(190, 76), CellPadding = UDim2.fromOffset(10, 10), SortOrder = Enum.SortOrder.LayoutOrder, HorizontalAlignment = Enum.HorizontalAlignment.Center, Parent = cards })
    local info = ovText(panel, { Size = UDim2.new(1, 0, 0, 18), Font = Enum.Font.Code, TextSize = 14, TextColor3 = fg, LayoutOrder = 4, Text = "" })
    local status = ovText(panel, { Size = UDim2.new(1, 0, 0, 16), Font = Enum.Font.Gotham, TextSize = 12, TextColor3 = dim, LayoutOrder = 5, Text = "" })

    local ind = ovNew("TextLabel", {
        Name = "Indicator", BackgroundTransparency = 1, Position = UDim2.fromOffset(10, 8), Size = UDim2.fromOffset(360, 40),
        TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Top, Font = Enum.Font.Code,
        TextSize = 14, TextStrokeTransparency = 0.4, TextColor3 = Color3.new(1, 1, 1), Visible = false, ZIndex = 3, Parent = g,
    })

    -- Botón flotante: activa o desactiva la pantalla sólida sin abrir el menú
    local screenToggle = ovNew("TextButton", {
        Name = "BlackScreenToggle", AnchorPoint = Vector2.new(1, 1), Position = UDim2.new(1, -18, 1, -18),
        Size = UDim2.fromOffset(142, 38), BackgroundColor3 = Color3.fromRGB(35, 115, 175),
        BorderSizePixel = 0, AutoButtonColor = true, Text = "", TextColor3 = Color3.new(1, 1, 1),
        Font = Enum.Font.GothamBold, TextSize = 12, Visible = false, ZIndex = 20, Parent = g,
    })
    ovNew("UICorner", { CornerRadius = UDim.new(0, 10), Parent = screenToggle })
    ovNew("UIStroke", { Color = Color3.fromRGB(120, 190, 235), Transparency = 0.2, Thickness = 1, Parent = screenToggle })

    parentGui(g)
    local o = { gui = g, cover = cover, panel = panel, title = title, hint = hint, cards = cards, info = info, status = status, ind = ind, toggle = screenToggle, refs = {} }
    screenToggle.MouseButton1Click:Connect(function()
        if not Perf.on.blackscreen then return end
        cover.Visible = not cover.Visible
        if cover.Visible then
            Perf.afkT0 = Perf.afkT0 or os.clock()
            Perf.refreshOverlay()
        end
    end)
    overlay = o

    task.spawn(function()
        local tick = 0
        local items = {}
        while alive() and overlay == o and g.Parent do
            tick = tick + 1
            if tick % 2 == 1 or #items == 0 then items = Cur.snapshot() end
            pcall(updateOverlay, o, items)
            task.wait(0.5)
        end
    end)
    return o
end

local function dropOverlayIfIdle()
    if overlay and not Perf.on.blackscreen and not Perf.on.indicator then
        pcall(function() overlay.gui:Destroy() end)
        overlay = nil
        Perf.afkT0 = nil
    end
end

function Perf.refreshOverlay()
    if overlay and overlay.gui.Parent then
        local bg = ovColors()
        overlay.cover.BackgroundColor3 = bg
        overlay.sig = nil
    end
end

---------------------------------------------------------------------
-- Nivel 1: optimización universal
---------------------------------------------------------------------
def("shadows", 1, {
    apply = function(store) setProp(store, Lighting, "GlobalShadows", false) end,
})

def("lighttech", 1, {
    apply = function(store) hsetRec(store, Lighting, "Technology", Enum.Technology.Compatibility) end,
    revert = restoreHidden,
})

def("posteffects", 1, {
    apply = function(store)
        local function one(d)
            if d:IsA("PostEffect") and d.Name ~= "MLBlur" then setProp(store, d, "Enabled", false) end
        end
        scan(one, Lighting)
        local cam = workspace.CurrentCamera
        if cam then scan(one, cam) end
    end,
    added = function(store, d)
        if d:IsA("PostEffect") and d.Name ~= "MLBlur" then setProp(store, d, "Enabled", false) end
    end,
})

def("decals", 1, {
    pass = function(store, d) if d:IsA("Decal") then setProp(store, d, "Transparency", 1) end end,
    apply = function(store)
        scan(function(d) if d:IsA("Decal") then setProp(store, d, "Transparency", 1) end end, workspace)
    end,
    added = function(store, d) if d:IsA("Decal") then setProp(store, d, "Transparency", 1) end end,
})

local function smoothPart(store, d)
    if d:IsA("BasePart") and not d:IsA("Terrain") then
        setProp(store, d, "Material", Enum.Material.SmoothPlastic)
        setProp(store, d, "Reflectance", 0)
    end
end
def("materials", 1, {
    pass = smoothPart,
    apply = function(store) scan(function(d) smoothPart(store, d) end, workspace) end,
    added = smoothPart,
})

local function killFx(store, d)
    if d:IsA("ParticleEmitter") or d:IsA("Smoke") or d:IsA("Fire") or d:IsA("Sparkles")
        or d:IsA("Trail") or d:IsA("Beam") then
        setProp(store, d, "Enabled", false)
    end
end
def("particles", 1, {
    pass = killFx,
    apply = function(store) scan(function(d) killFx(store, d) end, workspace) end,
    added = killFx,
})

def("grass", 1, {
    apply = function(store)
        local t = terrain()
        if t then hsetRec(store, t, "Decoration", false) end
    end,
    revert = restoreHidden,
})

def("water", 1, {
    apply = function(store)
        local t = terrain()
        if not t then return end
        setProp(store, t, "WaterWaveSize", 0)
        setProp(store, t, "WaterWaveSpeed", 0)
        setProp(store, t, "WaterReflectance", 0)
    end,
})

local function hideDecor(store, d)
    if isDecorPart(d) then setProp(store, d, "LocalTransparencyModifier", 1) end
end
def("mapdeco", 1, {
    pass = hideDecor,
    group = "ltm",
    apply = function(store) scan(function(d) hideDecor(store, d) end, workspace) end,
    added = hideDecor,
})

local function perfMesh(store, d)
    if d:IsA("MeshPart") then setProp(store, d, "RenderFidelity", Enum.RenderFidelity.Performance) end
end
def("fidelity", 1, {
    pass = perfMesh,
    apply = function(store) scan(function(d) perfMesh(store, d) end, workspace) end,
    added = perfMesh,
})

local function anchorPart(store, d)
    if not d:IsA("BasePart") or d:IsA("Terrain") or d.Anchored then return end
    if charOwner(d) or d:FindFirstAncestorWhichIsA("Tool") or d:FindFirstAncestorWhichIsA("Accessory") then return end
    if d.AssemblyLinearVelocity.Magnitude < 0.05 and d.AssemblyAngularVelocity.Magnitude < 0.05 then
        setProp(store, d, "Anchored", true)
    end
end
def("anchor", 1, {
    adv = true,
    pass = anchorPart,
    apply = function(store) scan(function(d) anchorPart(store, d) end, workspace) end,
})

local function noCollide(store, d, far)
    if d:IsA("BasePart") and not d:IsA("Terrain") then
        local decor = isDecorPart(d)
        if not decor and far then
            local cam = workspace.CurrentCamera
            if cam and not charOwner(d) and d.Size.Magnitude < 15
                and (d.Position - cam.CFrame.Position).Magnitude > 300 and not interactive(d) then
                decor = true
            end
        end
        if decor then
            setProp(store, d, "CanCollide", false)
            setProp(store, d, "CanTouch", false)
        end
    end
end
def("collisions", 1, {
    pass = function(store, d) noCollide(store, d, true) end,
    adv = true,
    apply = function(store) scan(function(d) noCollide(store, d, true) end, workspace) end,
    added = function(store, d) noCollide(store, d, false) end,
})

local function noShadow(store, d)
    if d:IsA("BasePart") then setProp(store, d, "CastShadow", false) end
end
def("shadowparts", 1, {
    pass = noShadow,
    apply = function(store) scan(function(d) noShadow(store, d) end, workspace) end,
    added = noShadow,
})

local function lessClothes(store, d)
    if not isOtherChar(d) then return end
    if d:IsA("Accessory") then
        local h = d:FindFirstChild("Handle")
        if h and h:IsA("BasePart") then setProp(store, h, "LocalTransparencyModifier", 1) end
    elseif d:IsA("Shirt") then setProp(store, d, "ShirtTemplate", "")
    elseif d:IsA("Pants") then setProp(store, d, "PantsTemplate", "")
    elseif d:IsA("ShirtGraphic") then setProp(store, d, "Graphic", "")
    elseif d:IsA("WrapLayer") then setProp(store, d, "Enabled", false)
    end
end
def("clothing", 1, {
    pass = lessClothes,
    group = "ltm",
    apply = function(store) scan(function(d) lessClothes(store, d) end, workspace) end,
    added = lessClothes,
})

def("quality", 1, {
    apply = function(store)
        local ok, r = pcall(function() return settings().Rendering end)
        if not ok or not r then return end
        if store.q == nil then store.q = r.QualityLevel end
        pcall(function() r.QualityLevel = Enum.QualityLevel.Level01 end)
    end,
    revert = function(store)
        local ok, r = pcall(function() return settings().Rendering end)
        if ok and r and store.q ~= nil then pcall(function() r.QualityLevel = store.q end) end
        store.q = nil
    end,
})

---------------------------------------------------------------------
-- Nivel 2: farm / AFK
---------------------------------------------------------------------
def("blackscreen", 2, {
    apply = function()
        local o = ensureOverlay()
        Perf.afkT0 = Perf.afkT0 or os.clock()
        o.cover.Visible = true
        Perf.refreshOverlay()
    end,
    revert = function()
        if overlay then overlay.cover.Visible = false end
        dropOverlayIfIdle()
    end,
})

def("indicator", 2, {
    apply = function()
        local o = ensureOverlay()
        Perf.afkT0 = Perf.afkT0 or os.clock()
        o.ind.Visible = true
    end,
    revert = function()
        if overlay then overlay.ind.Visible = false end
        dropOverlayIfIdle()
    end,
})

def("freezecam", 2, {
    apply = function(store)
        local cam = workspace.CurrentCamera
        if cam then setProp(store, cam, "CameraType", Enum.CameraType.Scriptable) end
    end,
})

local function hide3d(store, d)
    if d:IsA("BasePart") and not d:IsA("Terrain") then setProp(store, d, "LocalTransparencyModifier", 1) end
end
def("hide3d", 2, {
    pass = hide3d,
    group = "ltm",
    apply = function(store) scan(function(d) hide3d(store, d) end, workspace) end,
    added = hide3d,
})

def("hideui", 2, {
    apply = function(store)
        local pg = LP:FindFirstChildOfClass("PlayerGui")
        if not pg then return end
        local function hide(g)
            if g:IsA("ScreenGui") and g.Name ~= "MultiLoaderUI" and g.Name ~= "MLOverlay" and g.Name ~= "MLCrosshair" and g.Name ~= "MLHud" then
                setProp(store, g, "Enabled", false)
            end
        end
        for _, g in ipairs(pg:GetChildren()) do hide(g) end
        store.conn = pg.ChildAdded:Connect(function(g) task.wait(); pcall(hide, g) end)
    end,
    revert = function(store)
        if store.conn then pcall(function() store.conn:Disconnect() end); store.conn = nil end
        restore(store)
    end,
})

def("pauseanim", 2, {
    apply = function(store)
        Perf.animToken = (Perf.animToken or 0) + 1
        local token = Perf.animToken
        task.spawn(function()
            local animators, lastScan = {}, -100
            while alive() and Perf.on.pauseanim and Perf.animToken == token do
                if os.clock() - lastScan > 10 then
                    lastScan = os.clock()
                    local list = {}
                    for i, d in ipairs(workspace:GetDescendants()) do
                        if d:IsA("Animator") then list[#list + 1] = d end
                        if i % 800 == 0 then task.wait() end
                    end
                    animators = list
                end
                for _, a in ipairs(animators) do
                    pcall(function()
                        for _, tr in ipairs(a:GetPlayingAnimationTracks()) do
                            if store[tr] == nil then store[tr] = { Speed = tr.Speed } end
                            tr:AdjustSpeed(0)
                        end
                    end)
                end
                task.wait(1.2)
            end
        end)
    end,
    revert = function(store)
        Perf.animToken = (Perf.animToken or 0) + 1
        for tr, rec in pairs(store) do
            pcall(function() tr:AdjustSpeed(rec.Speed or 1) end)
        end
        for k in pairs(store) do store[k] = nil end
    end,
})

local function muteSound(store, d)
    if d:IsA("Sound") then setProp(store, d, "Volume", 0) end
end
def("mute", 2, {
    apply = function(store)
        local roots = { workspace, game:GetService("SoundService") }
        local pg = LP:FindFirstChildOfClass("PlayerGui")
        if pg then roots[#roots + 1] = pg end
        for _, root in ipairs(roots) do scan(function(d) muteSound(store, d) end, root) end
    end,
    added = muteSound,
})

def("gc", 2, {
    apply = function()
        Perf.gcToken = (Perf.gcToken or 0) + 1
        local token = Perf.gcToken
        task.spawn(function()
            local warned = false
            while alive() and Perf.on.gc and Perf.gcToken == token do
                local ok = pcall(collectgarbage, "collect") or pcall(collectgarbage, "step", 100000)
                if not ok and not warned then warned = true; log("info", "pf.gc_fail") end
                for _ = 1, 30 do
                    if not (alive() and Perf.on.gc and Perf.gcToken == token) then break end
                    task.wait(1)
                end
            end
        end)
    end,
    revert = function() Perf.gcToken = (Perf.gcToken or 0) + 1 end,
})

def("bgcap", 2, {
    apply = function(store)
        local f = lookup("setfpscap")
        if type(f) ~= "function" then return log("warn", "pf.nocap") end
        local function fg() return (cfg.fpsCap and cfg.fpsCap > 0) and cfg.fpsCap or 60 end
        store.c1 = UIS.WindowFocusReleased:Connect(function() pcall(f, 10) end)
        store.c2 = UIS.WindowFocused:Connect(function() pcall(f, fg()) end)
    end,
    revert = function(store)
        for _, k in ipairs({ "c1", "c2" }) do
            if store[k] then pcall(function() store[k]:Disconnect() end); store[k] = nil end
        end
        local f = lookup("setfpscap")
        if type(f) == "function" and cfg.fpsCap and cfg.fpsCap > 0 then pcall(f, cfg.fpsCap) end
    end,
})

---------------------------------------------------------------------
-- Nivel 3: ultra (render apagado)
---------------------------------------------------------------------
-- El método real de Roblox es Set3dRenderingEnabled; se prueban ambas escrituras
local function set3d(on)
    for _, name in ipairs({ "Set3dRenderingEnabled", "Set3DRenderingEnabled" }) do
        if pcall(function() RunService[name](RunService, on) end) then return true end
    end
    return false
end

def("render3d", 3, {
    apply = function()
        if not set3d(false) then log("error", "pf.render_fail") end
    end,
    revert = function() set3d(true) end,
})

def("pauserender", 3, {
    adv = true,
    apply = function(store)
        local gc = lookup("getconnections")
        if type(gc) ~= "function" then return log("warn", "pf.noconn") end
        local ok, list = pcall(gc, RunService.RenderStepped)
        if not ok or type(list) ~= "table" then return end
        store.list = {}
        for _, c in ipairs(list) do
            pcall(function() c:Disable(); store.list[#store.list + 1] = c end)
        end
        log("info", "pf.paused_conn", #store.list)
    end,
    revert = function(store)
        for _, c in ipairs(store.list or {}) do pcall(function() c:Enable() end) end
        store.list = nil
    end,
})

---------------------------------------------------------------------
-- Control de las opciones
---------------------------------------------------------------------
local function anyAdded()
    for key in pairs(Perf.on) do
        local d = Perf.defs[key]
        if d and d.added then return true end
    end
    return false
end

function Perf.updateWatcher()
    if anyAdded() then
        if #Perf.conns == 0 then
            local function onAdded(inst)
                for key in pairs(Perf.on) do
                    local d = Perf.defs[key]
                    if d and d.added then pcall(d.added, getStore(key), inst) end
                end
            end
            Perf.conns[1] = workspace.DescendantAdded:Connect(onAdded)
            Perf.conns[2] = Lighting.DescendantAdded:Connect(onAdded)
        end
    else
        for i, c in ipairs(Perf.conns) do
            pcall(function() c:Disconnect() end)
            Perf.conns[i] = nil
        end
    end
end

-- Las aplicaciones y reversiones se ejecutan una tras otra en un único hilo
Perf.queue = {}
function Perf.enqueue(fn)
    Perf.queue[#Perf.queue + 1] = fn
    if Perf.worker then return end
    Perf.worker = true
    task.spawn(function()
        while #Perf.queue > 0 and alive() do
            local f = table.remove(Perf.queue, 1)
            pcall(f)
            task.wait()
        end
        Perf.queue, Perf.worker = {}, false
    end)
end

function Perf.set(key, on)
    local d = Perf.defs[key]
    if not d then return end
    on = on and true or false
    if on == (Perf.on[key] == true) then return end
    Perf.on[key] = on or nil
    cfg.perf[key] = on
    local store = getStore(key)
    Perf.enqueue(function()
        if on then
            local ok, err = pcall(d.apply, store)
            if not ok then log("warn", "pf.apply_fail", T("p." .. key), firstLine(err)) end
        else
            if d.revert then pcall(d.revert, store) else restore(store) end
            if d.group then
                for k2, d2 in pairs(Perf.defs) do
                    if k2 ~= key and d2.group == d.group and Perf.on[k2] then
                        pcall(d2.apply, getStore(k2))
                    end
                end
            end
        end
        Perf.updateWatcher()
    end)
end

-- Al aplicar un nivel, las opciones que recorren el workspace se agrupan en UNA sola pasada:
-- un único GetDescendants() y, por cada instancia, se aplican todas las opciones nuevas.
function Perf.setLevel(level)
    wsSnap.list = nil
    local batch = {}
    for _, key in ipairs(Perf.order) do
        local d = Perf.defs[key]
        local want = d.level <= level
        if want and d.pass and Perf.on[key] ~= true then
            Perf.on[key] = true
            cfg.perf[key] = true
            batch[#batch + 1] = { fn = d.pass, store = getStore(key) }
        else
            Perf.set(key, want)
        end
    end
    if #batch > 0 then
        task.spawn(function()
            local ok, err = pcall(scan, function(inst)
                for _, b in ipairs(batch) do pcall(b.fn, b.store, inst) end
            end, workspace)
            if not ok then log("warn", "pf.apply_fail", "level", firstLine(err)) end
            Perf.updateWatcher()
        end)
    end
    Perf.updateWatcher()
end

function Perf.resetAll()
    for _, key in ipairs(Perf.order) do Perf.set(key, false) end
end

function Perf.applySaved()
    for key, on in pairs(cfg.perf) do
        if on and Perf.defs[key] then Perf.set(key, true) end
    end
end

-- Límite de FPS (requiere setfpscap en el executor)
function Perf.setFpsCap(n)
    cfg.fpsCap = n
    if n > 0 then
        local f = lookup("setfpscap")
        if type(f) ~= "function" then log("warn", "pf.nocap") return false end
        pcall(f, n)
    end
    return true
end

function Perf.shutdown()
    for _, key in ipairs(Perf.order) do
        if Perf.on[key] then Perf.on[key] = nil; local d = Perf.defs[key]; pcall(function() if d.revert then d.revert(getStore(key)) else restore(getStore(key)) end end) end
    end
    Perf.updateWatcher()
    if overlay then pcall(function() overlay.gui:Destroy() end); overlay = nil end
end

-- Si la sesión se mantiene estable 3 minutos, el contador de intentos de rejoin vuelve a 0
task.delay(180, function()
    if alive() then
        local g = guardLoad()
        if (g.n or 0) > 0 then g.n = 0; guardSave(g) end
    end
end)

-- Aplica lo guardado cuando terminan de cargar los scripts (o poco después si no hay ninguno)
-- Se puede llamar varias veces (también tras ejecuciones manuales): reaplicar es inocuo porque
-- Perf.set y setFpsCap ignoran lo que ya está activo. Solo se evitan llamadas casi simultáneas.
perfHook = function()
    if Perf.hookPending then return end
    Perf.hookPending = true
    task.delay(2, function()
        Perf.hookPending = false
        if not alive() then return end
        if cfg.fpsCap and cfg.fpsCap > 0 then Perf.setFpsCap(cfg.fpsCap) end
        if cfg.perfAuto then Perf.applySaved() end
    end)
end


local buildUI = (function()
---------------------------------------------------------------------
-- Interfaz v6: temas, componentes y utilidades
---------------------------------------------------------------------
local THEME_ORDER = { "glass", "dark", "logo" }

local THEMES = {
    glass = {
        glassy = true,
        Bg = Color3.new(1, 1, 1), BgT = 0.28,
        Card = Color3.fromRGB(255, 255, 255), CardT = 0.93,
        Field = Color3.fromRGB(90, 205, 235), FieldT = 0.84,
        Hover = Color3.fromRGB(120, 225, 245), HoverT = 0.68,
        Stroke = Color3.fromRGB(190, 238, 255), StrokeT = 0.6,
        Text = Color3.fromRGB(240, 249, 255), Dim = Color3.fromRGB(176, 208, 228), Faint = Color3.fromRGB(128, 160, 184),
        Accent = Color3.fromRGB(34, 211, 238), AccentHi = Color3.fromRGB(103, 232, 249), AccentText = Color3.fromRGB(4, 30, 42),
    },
    dark = {
        Bg = Color3.fromRGB(13, 13, 19), BgT = 0,
        Card = Color3.fromRGB(21, 21, 31), CardT = 0,
        Field = Color3.fromRGB(29, 29, 42), FieldT = 0,
        Hover = Color3.fromRGB(38, 38, 55), HoverT = 0,
        Stroke = Color3.fromRGB(42, 42, 60), StrokeT = 0,
        Text = Color3.fromRGB(236, 236, 246), Dim = Color3.fromRGB(140, 140, 168), Faint = Color3.fromRGB(88, 88, 112),
        Accent = Color3.fromRGB(124, 92, 255), AccentHi = Color3.fromRGB(150, 122, 255), AccentText = Color3.new(1, 1, 1),
    },
    logo = {
        watermark = true,
        Bg = Color3.fromRGB(9, 14, 26), BgT = 0.08,
        Card = Color3.fromRGB(18, 30, 50), CardT = 0.35,
        Field = Color3.fromRGB(30, 48, 74), FieldT = 0.3,
        Hover = Color3.fromRGB(44, 68, 100), HoverT = 0.2,
        Stroke = Color3.fromRGB(60, 96, 140), StrokeT = 0.35,
        Text = Color3.fromRGB(236, 244, 255), Dim = Color3.fromRGB(152, 176, 204), Faint = Color3.fromRGB(100, 124, 152),
        Accent = Color3.fromRGB(34, 211, 238), AccentHi = Color3.fromRGB(103, 232, 249), AccentText = Color3.fromRGB(4, 26, 38),
    },
}
for _, t in pairs(THEMES) do
    t.Good = Color3.fromRGB(110, 220, 150)
    t.Warn = Color3.fromRGB(240, 190, 80)
    t.Bad = Color3.fromRGB(245, 105, 105)
    t.White = Color3.new(1, 1, 1)
end

local P = {} -- tema activo
local function applyTheme(name)
    local t = THEMES[name] or THEMES.glass
    for k in pairs(P) do P[k] = nil end
    for k, v in pairs(t) do P[k] = v end
end
applyTheme(cfg.theme)

local F = {
    Bold = Font.fromEnum(Enum.Font.GothamBold),
    Med  = Font.fromEnum(Enum.Font.GothamMedium),
    Body = Font.fromEnum(Enum.Font.Gotham),
    Mono = Font.fromEnum(Enum.Font.Code),
}

local function mk(class, props)
    local o = Instance.new(class)
    local parent = props.Parent
    props.Parent = nil
    for k, v in pairs(props) do o[k] = v end
    o.Parent = parent
    return o
end

local function tw(o, goal, t, style)
    local tr = TweenService:Create(o, TweenInfo.new(t or 0.18, style or Enum.EasingStyle.Quint, Enum.EasingDirection.Out), goal)
    tr:Play()
    return tr
end

local function corner(o, r) return mk("UICorner", { CornerRadius = UDim.new(0, r), Parent = o }) end

local function stroke(o, color, transparency)
    return mk("UIStroke", {
        Color = color, Thickness = 1, Transparency = transparency or 0,
        ApplyStrokeMode = Enum.ApplyStrokeMode.Border, Parent = o,
    })
end

local function pad(o, t, r, b, l)
    return mk("UIPadding", {
        PaddingTop = UDim.new(0, t), PaddingRight = UDim.new(0, r),
        PaddingBottom = UDim.new(0, b), PaddingLeft = UDim.new(0, l), Parent = o,
    })
end

local function List(parent, gap, horizontal)
    return mk("UIListLayout", {
        Padding = UDim.new(0, gap), SortOrder = Enum.SortOrder.LayoutOrder,
        FillDirection = horizontal and Enum.FillDirection.Horizontal or Enum.FillDirection.Vertical,
        Parent = parent,
    })
end

local function surf(props, kind)
    props.BackgroundColor3 = P[kind]
    props.BackgroundTransparency = P[kind .. "T"]
    return props
end

local function Lbl(parent, text, size, color, font, props)
    props = props or {}
    props.Text, props.TextSize = text, size or 12
    props.TextColor3, props.FontFace = color or P.Text, font or F.Body
    props.BackgroundTransparency = 1
    props.TextXAlignment = props.TextXAlignment or Enum.TextXAlignment.Left
    props.Parent = parent
    return mk("TextLabel", props)
end

local function Scroll(parent, props)
    props.BackgroundTransparency = 1
    props.BorderSizePixel = 0
    props.ScrollBarThickness = 3
    props.ScrollBarImageColor3 = P.Stroke
    props.CanvasSize = UDim2.new()
    props.AutomaticCanvasSize = Enum.AutomaticSize.Y
    props.Parent = parent
    return mk("ScrollingFrame", props)
end

local function esc(s)
    return (tostring(s):gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"))
end

local function hex(c)
    return string.format("%02x%02x%02x", math.floor(c.R * 255 + 0.5), math.floor(c.G * 255 + 0.5), math.floor(c.B * 255 + 0.5))
end

local function mask(s)
    s = tostring(s)
    local n = #s
    if n <= 2 then return string.rep("*", n) end
    return s:sub(1, 1) .. string.rep("*", n - 2) .. s:sub(-1)
end

local function isPress(i)
    return i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch
end

local function clearChildren(frame)
    for _, c in ipairs(frame:GetChildren()) do
        if c:IsA("GuiObject") then c:Destroy() end
    end
end

local function variant(name)
    if name == "primary" then
        return { bg = P.Accent, bgT = 0.05, hover = P.AccentHi, hoverT = 0, text = P.AccentText, font = F.Bold, size = 13 }
    elseif name == "danger" then
        return { bg = Color3.fromRGB(150, 50, 62), bgT = P.glassy and 0.55 or 0.3, hover = Color3.fromRGB(190, 64, 78), hoverT = 0.3, text = P.Bad, font = F.Med, size = 12 }
    elseif name == "ghost" then
        return { bg = nil, hover = P.Hover, hoverT = P.HoverT, text = P.Dim, font = F.Med, size = 12 }
    end
    return { bg = P.Field, bgT = P.FieldT, hover = P.Hover, hoverT = P.HoverT, text = P.Text, font = F.Med, size = 12 }
end

local function Btn(parent, text, var, props)
    local v = variant(var or "soft")
    props = props or {}
    props.Text, props.AutoButtonColor, props.BorderSizePixel = text, false, 0
    props.FontFace, props.TextSize = v.font, props.TextSize or v.size
    props.TextColor3 = v.text
    props.BackgroundColor3 = v.bg or v.hover
    props.BackgroundTransparency = v.bg and v.bgT or 1
    props.Parent = parent
    local b = mk("TextButton", props)
    corner(b, 8)
    local sc = mk("UIScale", { Parent = b })
    b.MouseEnter:Connect(function()
        tw(b, { BackgroundColor3 = v.hover, BackgroundTransparency = v.hoverT })
    end)
    b.MouseLeave:Connect(function()
        tw(b, { BackgroundColor3 = v.bg or v.hover, BackgroundTransparency = v.bg and v.bgT or 1 }, 0.32)
    end)
    b.InputBegan:Connect(function(i) if isPress(i) then tw(sc, { Scale = 0.97 }, 0.08) end end)
    b.InputEnded:Connect(function(i) if isPress(i) then tw(sc, { Scale = 1 }, 0.18) end end)
    return b
end

local function Card(parent, props)
    props = props or {}
    surf(props, "Card")
    props.BorderSizePixel = 0
    props.Parent = parent
    local f = mk("Frame", props)
    corner(f, 8)
    if P.glassy then stroke(f, P.Stroke, 0.82) end
    return f
end

local function Field(parent, placeholder, pos, size)
    local t = mk("TextBox", surf({
        PlaceholderText = placeholder, Text = "", Position = pos, Size = size,
        TextColor3 = P.Text, PlaceholderColor3 = P.Faint,
        FontFace = F.Body, TextSize = 12, ClearTextOnFocus = false,
        TextXAlignment = Enum.TextXAlignment.Left, BorderSizePixel = 0,
        TextTruncate = Enum.TextTruncate.AtEnd, Parent = parent,
    }, "Field"))
    corner(t, 6)
    local st = stroke(t, P.Stroke, P.StrokeT)
    pad(t, 0, 8, 0, 8)
    t.Focused:Connect(function() tw(st, { Color = P.Accent, Transparency = 0 }, 0.12) end)
    t.FocusLost:Connect(function() tw(st, { Color = P.Stroke, Transparency = P.StrokeT }, 0.2) end)
    return t
end

local function Chip(parent, text, pos, w, get, set)
    local b = mk("TextButton", surf({
        Position = pos, Size = UDim2.fromOffset(w, 24), Text = text, AutoButtonColor = false,
        BorderSizePixel = 0, FontFace = F.Med, TextSize = 11, TextColor3 = P.Dim, Parent = parent,
    }, "Field"))
    corner(b, 12)
    local st = stroke(b, P.Stroke, P.StrokeT)
    local function render()
        local on = get()
        tw(b, {
            BackgroundColor3 = on and P.Accent or P.Field,
            BackgroundTransparency = on and 0.05 or P.FieldT,
            TextColor3 = on and P.AccentText or P.Dim,
        })
        st.Color = on and P.Accent or P.Stroke
    end
    b.MouseButton1Click:Connect(function() set(not get()); render() end)
    render()
    return { render = render }
end

local function Switch(parent, anchorPos, get, set)
    local sw = mk("TextButton", surf({
        AnchorPoint = Vector2.new(1, 0.5), Position = anchorPos, Size = UDim2.fromOffset(38, 22),
        Text = "", AutoButtonColor = false, BorderSizePixel = 0, Parent = parent,
    }, "Field"))
    corner(sw, 11)
    local knob = mk("Frame", {
        Size = UDim2.fromOffset(16, 16), Position = UDim2.fromOffset(3, 3),
        BackgroundColor3 = P.Dim, BorderSizePixel = 0, Parent = sw,
    })
    corner(knob, 8)
    local function render()
        local on = get()
        tw(sw, { BackgroundColor3 = on and P.Accent or P.Field, BackgroundTransparency = on and 0.05 or P.FieldT })
        tw(knob, { Position = UDim2.fromOffset(on and 19 or 3, 3), BackgroundColor3 = on and P.White or P.Dim })
    end
    sw.MouseButton1Click:Connect(function() set(not get()); render() end)
    render()
    return { render = render }
end

-- Botón con segundo clic para confirmar (evita borrados accidentales)
local function confirmable(btn, baseText, action)
    local armed = false
    btn.MouseButton1Click:Connect(function()
        if not armed then
            armed = true
            btn.Text = T("ui.sure")
            task.delay(3, function() if armed then armed = false; btn.Text = baseText end end)
        else
            armed = false
            btn.Text = baseText
            action()
        end
    end)
end

-- Logo dibujado con elementos de interfaz (sin imágenes externas)
local LOGO_A, LOGO_B = Color3.fromRGB(124, 92, 255), Color3.fromRGB(56, 189, 248)
local function Logo(parent, size, props)
    props = props or {}
    props.Size = UDim2.fromOffset(size, size)
    props.BackgroundColor3 = Color3.new(1, 1, 1)
    props.BorderSizePixel = 0
    props.Parent = parent
    local f = mk("Frame", props)
    corner(f, math.floor(size * 0.28))
    mk("UIGradient", { Color = ColorSequence.new(LOGO_A, LOGO_B), Rotation = 45, Parent = f })

    local ring = mk("Frame", {
        AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5),
        Size = UDim2.fromScale(0.58, 0.58), BackgroundTransparency = 1, BorderSizePixel = 0, Parent = f,
    })
    corner(ring, size)
    mk("UIStroke", { Color = Color3.new(1, 1, 1), Thickness = math.max(1.5, size * 0.065), Transparency = 0.08, Parent = ring })

    local n, tw_, th = 12, size * 0.24, size * 0.27
    local box = mk("Frame", {
        AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(0.5, size * 0.02, 0.5, 0),
        Size = UDim2.fromOffset(tw_, th), BackgroundTransparency = 1, Parent = f,
    })
    for i = 1, n do
        local h = th * (1 - (i - 1) / n)
        mk("Frame", {
            Position = UDim2.fromOffset((i - 1) * tw_ / n, (th - h) / 2),
            Size = UDim2.fromOffset(math.ceil(tw_ / n) + 0.5, h),
            BackgroundColor3 = Color3.new(1, 1, 1), BorderSizePixel = 0, Parent = box,
        })
    end
    return f
end

---------------------------------------------------------------------
-- Interfaz v6: estado compartido
---------------------------------------------------------------------
local conns, curGui, blurFx, gameNameCache = {}, nil, nil, nil
Perf.detecting = false

local function setBlur(on)
    if blurFx then pcall(function() blurFx:Destroy() end); blurFx = nil end
    if on then
        pcall(function()
            local b = Instance.new("BlurEffect")
            b.Name, b.Size = "MLBlur", 12
            b.Parent = Lighting
            blurFx = b
        end)
    end
end

local function closeUI()
    for _, c in ipairs(conns) do pcall(function() c:Disconnect() end) end
    conns = {}
    setBlur(false)
    uiHook, cdHook, afterAutoRun = nil, nil, nil
    Click.uiRect = nil
    if curGui then pcall(function() curGui:Destroy() end) end
    curGui = nil
end

local function cleanupAll()
    for _, c in ipairs(svc) do pcall(function() c:Disconnect() end) end
    svc = {}
    pcall(Perf.shutdown)
    pcall(Cross.destroy)
    pcall(Extra.destroy)
    closeUI()
    env.__ML_CLEANUP = nil
end
env.__ML_CLEANUP = cleanupAll

-- Resumen del estado de los scripts del juego actual
local function summarize()
    local ok, run, fail = 0, 0, 0
    for _, s in ipairs(autoList()) do
        if s.enabled ~= false then
            local st = state[game.PlaceId .. ":" .. s.name]
            if st then
                if st.status == "ok" then ok = ok + 1
                elseif st.status == "running" then run = run + 1
                elseif st.status == "failed" then fail = fail + 1 end
            end
        end
    end
    if fail > 0 then return T("st.err", fail), "Bad" end
    if run > 0 then return T("st.run"), "Warn" end
    if ok > 0 then return T("st.ok"), "Good" end
    return T("st.wait"), "Dim"
end

local function onoff(b) return b and "ON" or "OFF" end

local function richLog(line)
    local t = esc(line)
    t = (t:gsub("%[OK%]", ('<font color="#%s">[OK]</font>'):format(hex(P.Good))))
    t = (t:gsub("%[X%]", ('<font color="#%s">[X]</font>'):format(hex(P.Bad))))
    t = (t:gsub("%[!%]", ('<font color="#%s">[!]</font>'):format(hex(P.Warn))))
    return t
end

local STATUS = {
    ok = { "ss.ok", "Good" }, running = { "ss.run", "Warn" }, failed = { "ss.fail", "Bad" },
}

---------------------------------------------------------------------
-- Página de inicio: perfil, juego, scripts, teletransporte, log y estadísticas
---------------------------------------------------------------------
local function buildHome(parent, ctx)
    local home = {}

    -- Perfil
    local profile = Card(parent, { Position = UDim2.fromOffset(0, 0), Size = UDim2.fromOffset(276, 92) })
    local avatar = mk("ImageLabel", surf({
        Position = UDim2.fromOffset(12, 14), Size = UDim2.fromOffset(64, 64), BorderSizePixel = 0,
        Image = ("rbxthumb://type=AvatarHeadShot&id=%d&w=150&h=150"):format(LP.UserId), Parent = profile,
    }, "Field"))
    corner(avatar, 32)
    stroke(avatar, P.Accent, 0.2)
    local nameLbl = Lbl(profile, "", 15, P.Text, F.Bold, { Position = UDim2.fromOffset(88, 12), Size = UDim2.fromOffset(176, 18), TextTruncate = Enum.TextTruncate.AtEnd })
    local userLbl = Lbl(profile, "", 11, P.Dim, F.Med, { Position = UDim2.fromOffset(88, 32), Size = UDim2.fromOffset(176, 14), TextTruncate = Enum.TextTruncate.AtEnd })
    local idLbl = Lbl(profile, "", 10, P.Faint, F.Body, { Position = UDim2.fromOffset(88, 48), Size = UDim2.fromOffset(176, 12), TextTruncate = Enum.TextTruncate.AtEnd })
    local revealBtn = mk("TextButton", { Text = "", BackgroundTransparency = 1, Position = UDim2.fromOffset(88, 10), Size = UDim2.fromOffset(176, 52), Parent = profile })
    local pill = mk("Frame", surf({ Position = UDim2.fromOffset(88, 66), Size = UDim2.fromOffset(112, 18), BorderSizePixel = 0, Parent = profile }, "Field"))
    corner(pill, 9)
    local pillDot = mk("Frame", { Position = UDim2.fromOffset(8, 5), Size = UDim2.fromOffset(8, 8), BackgroundColor3 = P.Dim, BorderSizePixel = 0, Parent = pill })
    corner(pillDot, 4)
    local pillText = Lbl(pill, "", 10, P.Dim, F.Bold, { Position = UDim2.fromOffset(22, 0), Size = UDim2.new(1, -26, 1, 0), TextTruncate = Enum.TextTruncate.AtEnd })
    local censorBtn = Btn(profile, "", "soft", { Position = UDim2.fromOffset(206, 64), Size = UDim2.fromOffset(62, 22), TextSize = 10 })

    local revealUntil = 0
    local function applyName()
        local show = (not cfg.censor) or os.clock() < revealUntil
        nameLbl.Text = show and LP.DisplayName or mask(LP.DisplayName)
        userLbl.Text = "@" .. (show and LP.Name or mask(LP.Name))
        idLbl.Text = T("home.id_age", show and tostring(LP.UserId) or "*****", tostring(LP.AccountAge))
        censorBtn.Text = cfg.censor and T("home.show") or T("home.hide")
    end
    censorBtn.MouseButton1Click:Connect(function()
        cfg.censor = not cfg.censor
        revealUntil = 0
        saveConfig()
        applyName()
    end)
    revealBtn.MouseButton1Click:Connect(function()
        if cfg.censor then
            revealUntil = os.clock() + 6
            applyName()
            task.delay(6.2, applyName)
        end
    end)
    home.applyName = applyName

    -- Juego actual
    local gcard = Card(parent, { Position = UDim2.fromOffset(282, 0), Size = UDim2.fromOffset(286, 92) })
    local icon = mk("ImageLabel", surf({
        Position = UDim2.fromOffset(12, 14), Size = UDim2.fromOffset(64, 64), BorderSizePixel = 0,
        Image = ("rbxthumb://type=GameIcon&id=%d&w=150&h=150"):format(game.GameId), Parent = gcard,
    }, "Field"))
    corner(icon, 12)
    local gname = Lbl(gcard, gameInfo.name or ("Place " .. tostring(game.PlaceId)), 14, P.Text, F.Bold, { Position = UDim2.fromOffset(88, 12), Size = UDim2.fromOffset(186, 18), TextTruncate = Enum.TextTruncate.AtEnd })
    local gl1 = Lbl(gcard, "", 10, P.Dim, F.Med, { Position = UDim2.fromOffset(88, 32), Size = UDim2.fromOffset(186, 14), TextTruncate = Enum.TextTruncate.AtEnd })
    local gl2 = Lbl(gcard, "", 10, P.Dim, F.Med, { Position = UDim2.fromOffset(88, 48), Size = UDim2.fromOffset(186, 14), TextTruncate = Enum.TextTruncate.AtEnd })
    local gl3 = Lbl(gcard, "", 10, P.Faint, F.Body, { Position = UDim2.fromOffset(88, 66), Size = UDim2.fromOffset(110, 14), TextTruncate = Enum.TextTruncate.AtEnd })
    local linkBtn = Btn(gcard, T("home.link"), "primary", { Position = UDim2.fromOffset(204, 62), Size = UDim2.fromOffset(72, 22), TextSize = 11, Visible = false })
    linkBtn.MouseButton1Click:Connect(function()
        ctx.showTab("scripts")
        log("info", "u.link_hint")
    end)
    fetchGameName()

    -- Scripts en ejecución
    local sc = Card(parent, { Position = UDim2.fromOffset(0, 98), Size = UDim2.fromOffset(276, 120) })
    Lbl(sc, T("home.scripts"), 10, P.Faint, F.Bold, { Position = UDim2.fromOffset(12, 8), Size = UDim2.fromOffset(130, 12), TextTruncate = Enum.TextTruncate.AtEnd })
    local counts = Lbl(sc, "", 10, P.Dim, F.Med, { Position = UDim2.fromOffset(120, 8), Size = UDim2.fromOffset(144, 12), TextXAlignment = Enum.TextXAlignment.Right })
    local rowsList = Scroll(sc, { Position = UDim2.fromOffset(8, 26), Size = UDim2.new(1, -16, 1, -32) })
    List(rowsList, 3)

    -- Teletransporte automático
    local tp = Card(parent, { Position = UDim2.fromOffset(282, 98), Size = UDim2.fromOffset(286, 120) })
    Lbl(tp, T("home.tp"), 10, P.Faint, F.Bold, { Position = UDim2.fromOffset(12, 8), Size = UDim2.fromOffset(262, 12), TextTruncate = Enum.TextTruncate.AtEnd })
    local tpLine = Lbl(tp, "", 10, P.Dim, F.Med, { Position = UDim2.fromOffset(12, 26), Size = UDim2.fromOffset(264, 14), TextTruncate = Enum.TextTruncate.AtEnd })
    local tpEvents = Lbl(tp, "", 10, P.Dim, F.Mono, {
        Position = UDim2.fromOffset(12, 46), Size = UDim2.fromOffset(264, 68),
        TextWrapped = true, TextYAlignment = Enum.TextYAlignment.Top, ClipsDescendants = true,
    })

    -- Mini log
    local mini = Card(parent, { Position = UDim2.fromOffset(0, 224), Size = UDim2.fromOffset(362, 72) })
    Lbl(mini, T("home.log"), 9, P.Faint, F.Bold, { Position = UDim2.fromOffset(12, 6), Size = UDim2.fromOffset(100, 10) })
    local miniLog = Lbl(mini, "", 10, P.Dim, F.Mono, {
        Position = UDim2.fromOffset(12, 20), Size = UDim2.fromOffset(340, 48), RichText = true,
        TextYAlignment = Enum.TextYAlignment.Top, ClipsDescendants = true,
    })

    -- Estadísticas de ejecución
    local st = Card(parent, { Position = UDim2.fromOffset(368, 224), Size = UDim2.fromOffset(200, 72) })
    Lbl(st, T("home.stats"), 9, P.Faint, F.Bold, { Position = UDim2.fromOffset(12, 6), Size = UDim2.fromOffset(176, 10), TextTruncate = Enum.TextTruncate.AtEnd })
    local st1 = Lbl(st, "", 10, P.Text, F.Med, { Position = UDim2.fromOffset(12, 20), Size = UDim2.fromOffset(180, 13), TextTruncate = Enum.TextTruncate.AtEnd })
    local st2 = Lbl(st, "", 10, P.Dim, F.Med, { Position = UDim2.fromOffset(12, 35), Size = UDim2.fromOffset(180, 13), TextTruncate = Enum.TextTruncate.AtEnd })
    local st3 = Lbl(st, "", 10, P.Dim, F.Med, { Position = UDim2.fromOffset(12, 50), Size = UDim2.fromOffset(180, 13), TextTruncate = Enum.TextTruncate.AtEnd })

    local lastSig
    local function count(g)
        local t, e = 0, 0
        if g then
            for _, s in ipairs(g.scripts) do
                t = t + 1
                if s.enabled ~= false then e = e + 1 end
            end
        end
        return t, e
    end

    local function rebuildRows(entries)
        clearChildren(rowsList)
        if #entries == 0 then
            Lbl(rowsList, T("home.noscripts"), 10, P.Faint, F.Body, {
                Size = UDim2.new(1, 0, 0, 40), TextWrapped = true, TextYAlignment = Enum.TextYAlignment.Top,
            })
            return
        end
        for i, e in ipairs(entries) do
            local row = mk("Frame", surf({ Size = UDim2.new(1, 0, 0, 22), LayoutOrder = i, BorderSizePixel = 0, Parent = rowsList }, "Field"))
            corner(row, 6)
            local dot = mk("Frame", { Position = UDim2.fromOffset(8, 7), Size = UDim2.fromOffset(8, 8), BackgroundColor3 = P[e.color], BorderSizePixel = 0, Parent = row })
            corner(dot, 4)
            Lbl(row, e.name, 11, P.Text, F.Med, { Position = UDim2.fromOffset(24, 0), Size = UDim2.new(1, -120, 1, 0), TextTruncate = Enum.TextTruncate.AtEnd })
            Lbl(row, e.text, 10, P[e.color], F.Med, {
                AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -8, 0, 0), Size = UDim2.fromOffset(96, 22),
                TextXAlignment = Enum.TextXAlignment.Right, TextTruncate = Enum.TextTruncate.AtEnd,
            })
        end
    end

    function home.refresh()
        local text, colorKey = summarize()
        pillText.Text, pillText.TextColor3 = text, P[colorKey]
        pillDot.BackgroundColor3 = P[colorKey]
        home.statusColor = P[colorKey]
        applyName()
        if gameInfo.name then gname.Text = gameInfo.name end

        -- Juego y perfil detectado
        local k, kind = currentGameKey()
        local pg = k and cfg.games[k]
        gl1.Text = T("home.place", tostring(game.PlaceId), #Players:GetPlayers(), Players.MaxPlayers)
        gl2.Text = T("home.profile", Perf.detecting and T("home.detecting") or (pg and (pg.name .. (kind == "uni" and (" " .. T("home.byuni")) or "")) or T("home.noprofile")))
        gl3.Text = T("home.server", (game.JobId ~= "" and game.JobId:sub(1, 8)) or T("home.local"))
        linkBtn.Visible = (pg == nil and not Perf.detecting)

        -- Scripts: globales primero, luego los del juego
        local gg = cfg.games["*"]
        local ot, oe = count(pg)
        local gt, ge = count(gg)
        counts.Text = T("home.counts", oe, ot, ge, gt)

        local entries, sig = {}, {}
        local function add(g, tag)
            if not g then return end
            for _, s in ipairs(g.scripts) do
                if s.enabled ~= false then
                    local stt = state[game.PlaceId .. ":" .. s.name]
                    local info = STATUS[stt and stt.status or ""] or { "ss.pend", "Faint" }
                    local txt = T(info[1]) .. (tag and ("  " .. T(tag)) or "")
                    entries[#entries + 1] = { name = s.name, text = txt, color = info[2] }
                    sig[#sig + 1] = s.name .. txt
                end
            end
        end
        add(gg, "ss.global")
        if k and k ~= "*" then add(pg, nil) end
        local signature = table.concat(sig, "|") .. LANG
        if signature ~= lastSig then
            lastSig = signature
            rebuildRows(entries)
        end

        -- Teletransporte automático
        local g = guardCache or guardLoad()
        local rj = cfg.rejoin
        tpLine.Text = T("home.tpline", onoff(rj.onDisconnect), g.n or 0, rj.maxTries, onoff(cfg.persist))
        local ev = {}
        for i = #g.log, math.max(1, #g.log - 3), -1 do
            local e = g.log[i]
            local label = e.c and T("tp." .. e.c, e.a or "", e.b or "") or tostring(e.s or "")
            ev[#ev + 1] = os.date("%H:%M:%S", e.t) .. "  " .. label
        end
        tpEvents.Text = (#ev > 0) and table.concat(ev, "\n") or T("home.noevents")

        -- Mini log
        local lines = {}
        for i = #fullLog, 1, -1 do
            local l = fullLog[i]
            if l:find("%[OK%]") or l:find("%[X%]") or l:find("%[!%]") or l:find("%[i%]") then
                table.insert(lines, 1, richLog(l))
                if #lines >= 4 then break end
            end
        end
        miniLog.Text = table.concat(lines, "\n")

        -- Estadísticas
        st1.Text = T("home.st1", stats.runs, stats.ok, stats.fail)
        st2.Text = T("home.st2", stats.retries, stats.rejoins)
        st3.Text = T("home.st3", fmtTime(os.clock() - SESSION_T0))
    end

    return home
end

---------------------------------------------------------------------
-- Página de scripts: juegos, lista y editor
---------------------------------------------------------------------
local function buildScripts(parent)
    local sp = {}
    local RX = 160

    local gamesCard = Card(parent, { Size = UDim2.fromOffset(150, 228) })
    local gamesList = Scroll(gamesCard, { Size = UDim2.new(1, -8, 1, -38), Position = UDim2.fromOffset(4, 4) })
    List(gamesList, 3)
    pad(gamesList, 0, 4, 0, 0)
    local btnLink = Btn(gamesCard, T("sc.link"), "soft", {
        AnchorPoint = Vector2.new(0, 1), Position = UDim2.new(0, 4, 1, -4), Size = UDim2.fromOffset(106, 26), TextSize = 11,
    })
    local delGameBtn = Btn(gamesCard, "×", "ghost", {
        AnchorPoint = Vector2.new(1, 1), Position = UDim2.new(1, -4, 1, -4), Size = UDim2.fromOffset(26, 26), TextSize = 16,
    })

    local btnNewGame  = Btn(parent, T("sc.new_game"),  "soft", { Position = UDim2.fromOffset(0, 232),  Size = UDim2.fromOffset(73, 30) })
    local btnThisGame = Btn(parent, T("sc.this"), "soft", { Position = UDim2.fromOffset(77, 232), Size = UDim2.fromOffset(73, 30) })
    local btnGlobal   = Btn(parent, T("sc.global"), "soft", { Position = UDim2.fromOffset(0, 266), Size = UDim2.fromOffset(150, 30) })

    local idBox    = Field(parent, T("sc.ids_ph"), UDim2.fromOffset(RX, 0), UDim2.fromOffset(168, 30))
    local gnBox    = Field(parent, T("sc.name_ph"), UDim2.fromOffset(RX + 174, 0), UDim2.fromOffset(130, 30))
    local btnApply = Btn(parent, T("sc.apply"), "primary", { Position = UDim2.fromOffset(RX + 310, 0), Size = UDim2.fromOffset(98, 30) })

    local scriptsCard = Card(parent, { Position = UDim2.fromOffset(RX, 36), Size = UDim2.fromOffset(408, 86) })
    local scriptsList = Scroll(scriptsCard, { Size = UDim2.new(1, -8, 1, -8), Position = UDim2.fromOffset(4, 4) })
    List(scriptsList, 3)
    pad(scriptsList, 0, 4, 0, 0)

    local editor = Card(parent, { Position = UDim2.fromOffset(RX, 128), Size = UDim2.fromOffset(408, 168) })
    local nameBox  = Field(editor, T("sc.script_name"), UDim2.fromOffset(8, 8), UDim2.fromOffset(200, 26))
    local sigBox   = Field(editor, T("sc.sig_ph"), UDim2.fromOffset(214, 8), UDim2.fromOffset(186, 26))
    local urlBox   = Field(editor, T("sc.url_ph"), UDim2.fromOffset(8, 38), UDim2.fromOffset(392, 26))
    local preBox   = Field(editor, T("sc.pre_ph"), UDim2.fromOffset(8, 68), UDim2.fromOffset(200, 26))
    local delayBox = Field(editor, T("sc.delay_ph"), UDim2.fromOffset(214, 68), UDim2.fromOffset(60, 26))
    local waitBox  = Field(editor, T("sc.wait_ph"), UDim2.fromOffset(280, 68), UDim2.fromOffset(120, 26))

    local form = { verify = true, vigilar = false, rejoin = false }
    local chipVerify = Chip(editor, T("sc.verify"), UDim2.fromOffset(8, 98), 112, function() return form.verify end, function(v) form.verify = v end)
    local chipWatch  = Chip(editor, T("sc.watch"), UDim2.fromOffset(126, 98), 70, function() return form.vigilar end, function(v) form.vigilar = v end)
    local chipRejoin = Chip(editor, T("sc.rejoin"), UDim2.fromOffset(202, 98), 108, function() return form.rejoin end, function(v) form.rejoin = v end)

    local btnSave = Btn(editor, T("sc.save"),  "primary", { Position = UDim2.fromOffset(8, 130),   Size = UDim2.fromOffset(100, 30) })
    local btnNew  = Btn(editor, T("sc.new"),    "soft",    { Position = UDim2.fromOffset(114, 130), Size = UDim2.fromOffset(70, 30) })
    local btnTest = Btn(editor, T("sc.test"),   "soft",    { Position = UDim2.fromOffset(190, 130), Size = UDim2.fromOffset(80, 30) })
    local btnDel  = Btn(editor, T("sc.delete"), "danger",  { Position = UDim2.fromOffset(276, 130), Size = UDim2.fromOffset(90, 30) })

    local selGame, selScript = nil, nil
    local function getGame() return selGame and cfg.games[selGame] end

    local function idsText(id)
        local g = cfg.games[id]
        local t = id
        if g and g.ids and #g.ids > 0 then t = t .. ", " .. table.concat(g.ids, ", ") end
        return t
    end

    local function clearForm()
        selScript = nil
        nameBox.Text, urlBox.Text, preBox.Text, delayBox.Text = "", "", "", ""
        sigBox.Text, waitBox.Text = "", ""
        form.verify, form.vigilar, form.rejoin = true, false, false
        chipVerify.render(); chipWatch.render(); chipRejoin.render()
    end

    local refreshScripts, refreshGames

    local rowRefs = {}
    -- Cambiar la selección solo repinta las dos filas afectadas (sin reconstruir toda la lista)
    local function paintRow(i, sel)
        local r = rowRefs[i]
        if not r then return end
        local kind = sel and "Hover" or "Field"
        r.row.BackgroundColor3, r.row.BackgroundTransparency = P[kind], P[kind .. "T"]
        if sel and not r.stroke then
            r.stroke = stroke(r.row, P.Accent, 0)
        elseif not sel and r.stroke then
            r.stroke:Destroy(); r.stroke = nil
        end
    end

    function refreshScripts()
        clearChildren(scriptsList)
        rowRefs = {}
        local g = getGame()
        if not g then return end
        for i, s in ipairs(g.scripts) do
            local sel = (i == selScript)
            local row = mk("Frame", surf({ Size = UDim2.new(1, 0, 0, 28), BorderSizePixel = 0, LayoutOrder = i, Parent = scriptsList }, sel and "Hover" or "Field"))
            corner(row, 6)
            rowRefs[i] = { row = row, stroke = sel and stroke(row, P.Accent, 0) or nil }

            local on = s.enabled ~= false
            local sw = mk("TextButton", {
                Position = UDim2.fromOffset(6, 6), Size = UDim2.fromOffset(30, 16), Text = "", AutoButtonColor = false,
                BackgroundColor3 = on and P.Accent or P.Stroke, BackgroundTransparency = on and 0.05 or 0.4,
                BorderSizePixel = 0, Parent = row,
            })
            corner(sw, 8)
            local knob = mk("Frame", {
                Position = UDim2.fromOffset(on and 16 or 2, 2), Size = UDim2.fromOffset(12, 12),
                BackgroundColor3 = on and P.White or P.Dim, BorderSizePixel = 0, Parent = sw,
            })
            corner(knob, 6)
            sw.MouseButton1Click:Connect(function()
                s.enabled = not on
                saveConfig(); refreshScripts()
            end)

            local function move(delta)
                local j = i + delta
                if j < 1 or j > #g.scripts then return end
                g.scripts[i], g.scripts[j] = g.scripts[j], g.scripts[i]
                if selScript == i then selScript = j elseif selScript == j then selScript = i end
                saveConfig(); refreshScripts()
            end
            local up   = Btn(row, "↑", "ghost", { AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -30, 0.5, 0), Size = UDim2.fromOffset(22, 22) })
            local down = Btn(row, "↓", "ghost", { AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -6, 0.5, 0), Size = UDim2.fromOffset(22, 22) })
            up.MouseButton1Click:Connect(function() move(-1) end)
            down.MouseButton1Click:Connect(function() move(1) end)

            local tags = ""
            if s.vigilar then tags = tags .. "  " .. T("sc.tag_watch") end
            if s.rejoin then tags = tags .. "  " .. T("sc.tag_rejoin") end
            local ssT = cfg.sstats[s.name]
            if ssT and ((ssT.ok or 0) + (ssT.fail or 0)) > 0 then
                tags = tags .. "  " .. T("sc.tag_stat", ssT.ok or 0, ssT.fail or 0)
            end
            if ssT and cfg.fuse.enabled and (ssT.streak or 0) >= cfg.fuse.max then
                tags = tags .. "  " .. T("sc.tag_fuse")
            end
            local pick = mk("TextButton", {
                Text = esc(s.name) .. ((tags ~= "") and ("<font size=\"10\" color=\"#" .. hex(P.Faint) .. "\">" .. esc(tags) .. "</font>") or ""),
                RichText = true, Position = UDim2.fromOffset(42, 0), Size = UDim2.new(1, -78, 1, 0),
                BackgroundTransparency = 1, TextColor3 = on and P.Text or P.Faint, FontFace = F.Med, TextSize = 12,
                TextXAlignment = Enum.TextXAlignment.Left, TextTruncate = Enum.TextTruncate.AtEnd, Parent = row,
            })
            pick.MouseButton1Click:Connect(function()
                local prev = selScript
                selScript = i
                nameBox.Text, urlBox.Text, preBox.Text = s.name, s.url, s.pre or ""
                delayBox.Text = tostring(s.delay or 0)
                sigBox.Text, waitBox.Text = s.sig or "", s.waitFor or ""
                form.verify, form.vigilar, form.rejoin = s.verify ~= false, s.vigilar == true, s.rejoin == true
                chipVerify.render(); chipWatch.render(); chipRejoin.render()
                if prev and prev ~= i then paintRow(prev, false) end
                paintRow(i, true)
            end)
        end
    end

    local function selectGame(id)
        selGame = id
        clearForm()
        local g = getGame()
        idBox.Text = id and idsText(id) or ""
        gnBox.Text = g and g.name or ""
        refreshScripts()
    end

    function refreshGames()
        clearChildren(gamesList)
        local ids = {}
        for id in pairs(cfg.games) do table.insert(ids, id) end
        table.sort(ids, function(a, b)
            if a == "*" then return true elseif b == "*" then return false end
            return a < b
        end)
        local cur = currentGameKey()
        for i, id in ipairs(ids) do
            local g = cfg.games[id]
            local sel = (id == selGame)
            local extra = (g.ids and #g.ids > 0) and (" +" .. #g.ids) or ""
            local b = mk("TextButton", surf({
                Size = UDim2.new(1, 0, 0, 40), LayoutOrder = i, AutoButtonColor = false, BorderSizePixel = 0,
                TextColor3 = P.Text, FontFace = F.Med, TextSize = 12, RichText = true,
                TextXAlignment = Enum.TextXAlignment.Left, TextTruncate = Enum.TextTruncate.AtEnd,
                Text = ("%s%s\n<font size=\"10\" color=\"#%s\">%s</font>"):format(
                    (id == cur) and "* " or "", esc(g.name), hex(P.Faint), id == "*" and esc(T("sc.all_games")) or (id .. extra)),
                Parent = gamesList,
            }, sel and "Hover" or "Field"))
            corner(b, 6)
            pad(b, 0, 6, 0, 10)
            if sel then stroke(b, P.Accent, 0) end
            b.MouseButton1Click:Connect(function() selectGame(id); refreshGames() end)
        end
    end

    -- Juegos
    btnNewGame.MouseButton1Click:Connect(function()
        local id = "0"
        while cfg.games[id] do id = id .. "0" end
        cfg.games[id] = { name = T("sc.new_name"), scripts = {}, ids = {}, uni = {} }
        saveConfig(); selectGame(id); refreshGames()
        log("info", "u.game_created")
    end)

    btnThisGame.MouseButton1Click:Connect(function()
        local id = tostring(game.PlaceId)
        if not cfg.games[id] then
            cfg.games[id] = { name = T("sc.game_n", id), scripts = {}, ids = {}, uni = { tostring(game.GameId) } }
            saveConfig()
        end
        selectGame(id); refreshGames()
        log("info", "u.game_added", id)
    end)

    btnGlobal.MouseButton1Click:Connect(function()
        if not cfg.games["*"] then
            cfg.games["*"] = { name = T("sc.all_games"), scripts = {}, ids = {}, uni = {} }
            saveConfig()
        end
        selectGame("*"); refreshGames()
        log("info", "u.global_info")
    end)

    btnApply.MouseButton1Click:Connect(function()
        local g = getGame()
        if not g then return log("error", "u.need_game") end
        local list = {}
        for tok in idBox.Text:gmatch("[^,%s]+") do table.insert(list, tok) end
        if selGame == "*" then list = { "*" } end
        if #list == 0 then return log("error", "u.need_id") end
        for _, t in ipairs(list) do
            if not t:match("^%d+$") and t ~= "*" then
                return log("error", "u.bad_ids")
            end
        end
        local newId = list[1]
        if newId ~= selGame and cfg.games[newId] then
            return log("error", "u.id_exists")
        end
        if gnBox.Text ~= "" then g.name = gnBox.Text end
        g.ids = {}
        for i = 2, #list do
            if list[i] ~= newId and list[i] ~= "*" then table.insert(g.ids, list[i]) end
        end
        if newId ~= selGame then
            cfg.games[newId] = g
            cfg.games[selGame] = nil
            selGame = newId
        end
        saveConfig(); refreshGames()
        idBox.Text = idsText(selGame)
        log("ok", "u.game_updated")
    end)

    -- Vincular el lugar actual (y su universo) al juego seleccionado
    btnLink.MouseButton1Click:Connect(function()
        local g = getGame()
        if not g or selGame == "*" then
            return log("error", "u.link_select")
        end
        local pid, uid = tostring(game.PlaceId), tostring(game.GameId)
        local already = (pid == selGame)
        for _, x in ipairs(g.ids or {}) do
            if x == pid then already = true end
        end
        if not already then
            if cfg.games[pid] then
                return log("error", "u.link_own", cfg.games[pid].name)
            end
            for _, other in pairs(cfg.games) do
                for _, x in ipairs(other.ids or {}) do
                    if x == pid then return log("error", "u.link_other", other.name) end
                end
            end
            g.ids = g.ids or {}
            table.insert(g.ids, pid)
        end
        -- También se recuerda el universo para detectar todos los lugares del juego
        g.uni = g.uni or {}
        local hasUni = false
        for _, x in ipairs(g.uni) do if x == uid then hasUni = true end end
        if not hasUni and uid ~= "0" then table.insert(g.uni, uid) end
        saveConfig()
        idBox.Text = idsText(selGame)
        refreshGames()
        log("ok", "u.link_ok", pid, g.name)
    end)

    confirmable(delGameBtn, "×", function()
        if not selGame then return end
        cfg.games[selGame] = nil
        saveConfig()
        selGame = nil; clearForm(); clearChildren(scriptsList)
        idBox.Text, gnBox.Text = "", ""
        refreshGames()
        log("info", "u.game_deleted")
    end)

    -- Scripts
    btnSave.MouseButton1Click:Connect(function()
        local g = getGame()
        if not g then return log("error", "u.need_game2") end
        local name = nameBox.Text
        local url = (urlBox.Text:gsub("^%s+", ""):gsub("%s+$", ""))
        if name == "" or url == "" then return log("error", "u.name_url") end
        if isUrl(url) then
            url = (url:gsub("%s", ""))
        elseif not isLocalFile(url) then
            return log("error", "u.bad_url")
        end
        for i, other in ipairs(g.scripts) do
            if other.name == name and i ~= selScript then
                return log("error", "u.dup_name")
            end
        end
        local data = {
            name = name, url = url, pre = preBox.Text, verify = form.verify,
            vigilar = form.vigilar, rejoin = form.rejoin,
            delay = math.max(0, tonumber(delayBox.Text) or 0),
        }
        local sigT = (sigBox.Text:gsub("^%s+", ""):gsub("%s+$", ""))
        local waitT = (waitBox.Text:gsub("^%s+", ""):gsub("%s+$", ""))
        data.sig = sigT ~= "" and sigT or nil
        data.waitFor = waitT ~= "" and waitT or nil
        if selScript and g.scripts[selScript] then
            data.enabled = g.scripts[selScript].enabled ~= false
            g.scripts[selScript] = data
            log("ok", "u.script_updated")
        else
            data.enabled = true
            table.insert(g.scripts, data)
            selScript = #g.scripts
            log("ok", "u.script_added")
        end
        saveConfig(); refreshScripts()
    end)

    btnNew.MouseButton1Click:Connect(function() clearForm(); refreshScripts() end)

    btnTest.MouseButton1Click:Connect(function()
        local g = getGame()
        local s = g and selScript and g.scripts[selScript]
        if not s then return log("error", "u.pick_script") end
        runList({ s }, true, true, false)
    end)

    confirmable(btnDel, T("sc.delete"), function()
        local g = getGame()
        if g and selScript and g.scripts[selScript] then
            table.remove(g.scripts, selScript)
            saveConfig(); clearForm(); refreshScripts()
            log("info", "u.script_deleted")
        end
    end)

    function sp.run()
        local g = getGame()
        if not g then return log("error", "u.need_game3") end
        if selGame ~= "*" and selGame ~= currentGameKey() then
            log("warn", "u.not_current", tostring(game.PlaceId))
        end
        runList(g.scripts, true, false, false)
    end

    function sp.init()
        selectGame(currentGameKey() or (cfg.games["*"] and "*") or next(cfg.games))
        refreshGames()
    end

    return sp
end

---------------------------------------------------------------------
-- Página de rendimiento
---------------------------------------------------------------------
local FPS_STEPS = { 0, 30, 60, 90, 120, 144, 240, 999 }

local function capLabel(n)
    if n == 0 then return T("pf.cap_auto") end
    if n == 999 then return "∞" end
    return tostring(n)
end

local function buildPerf(page, ctx)
    local pf = {}
    local order = 0
    local function ord() order = order + 1 return order end

    local function Section(title)
        Lbl(page, title, 10, P.Faint, F.Bold, { Size = UDim2.new(1, 0, 0, 18), LayoutOrder = ord(), TextTruncate = Enum.TextTruncate.AtEnd })
    end

    local function ToggleRow(title, desc, get, set)
        local row = Card(page, { Size = UDim2.new(1, 0, 0, 44), LayoutOrder = ord() })
        Lbl(row, title, 12, P.Text, F.Med, { Position = UDim2.fromOffset(12, 6), Size = UDim2.new(1, -70, 0, 16), TextTruncate = Enum.TextTruncate.AtEnd })
        Lbl(row, desc, 10, P.Faint, F.Body, { Position = UDim2.fromOffset(12, 23), Size = UDim2.new(1, -70, 0, 14), TextTruncate = Enum.TextTruncate.AtEnd })
        return Switch(row, UDim2.new(1, -12, 0.5, 0), get, function(v) set(v); saveConfig() end)
    end

    -- FPS boost: métricas y límite de FPS
    Section(T("pf.sec_boost"))
    local live = Card(page, { Size = UDim2.new(1, 0, 0, 44), LayoutOrder = ord() })
    local liveLbl = Lbl(live, "", 13, P.Text, F.Bold, { Position = UDim2.fromOffset(12, 6), Size = UDim2.new(1, -150, 0, 18), TextTruncate = Enum.TextTruncate.AtEnd })
    Lbl(live, T("pf.cap_d"), 10, P.Faint, F.Body, { Position = UDim2.fromOffset(12, 25), Size = UDim2.new(1, -150, 0, 14), TextTruncate = Enum.TextTruncate.AtEnd })
    local capBtn = Btn(live, "", "primary", { AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -12, 0.5, 0), Size = UDim2.fromOffset(124, 28) })
    local function renderCap() capBtn.Text = T("pf.cap_btn", capLabel(cfg.fpsCap or 0)) end
    renderCap()
    capBtn.MouseButton1Click:Connect(function()
        local idx = 1
        for i, v in ipairs(FPS_STEPS) do if v == (cfg.fpsCap or 0) then idx = i end end
        local nextV = FPS_STEPS[(idx % #FPS_STEPS) + 1]
        if Perf.setFpsCap(nextV) then
            log("info", "pf.cap_set", capLabel(nextV))
        end
        saveConfig(); renderCap()
    end)

    -- Niveles
    Section(T("pf.sec_levels"))
    local presets = mk("Frame", { Size = UDim2.new(1, 0, 0, 30), BackgroundTransparency = 1, LayoutOrder = ord(), Parent = page })
    mk("UIGridLayout", { CellSize = UDim2.fromOffset(134, 30), CellPadding = UDim2.fromOffset(6, 6), SortOrder = Enum.SortOrder.LayoutOrder, Parent = presets })
    local toggles = {}
    local function renderAll() for _, t in pairs(toggles) do t.render() end end
    for lvl = 1, 3 do
        local b = Btn(presets, T("pf.l" .. lvl), lvl == 3 and "primary" or "soft", { LayoutOrder = lvl })
        b.MouseButton1Click:Connect(function()
            Perf.setLevel(lvl)
            saveConfig()
            task.delay(0.3, renderAll)
            log("ok", "pf.applied", lvl)
        end)
    end
    local btnReset = Btn(presets, T("pf.reset"), "danger", { LayoutOrder = 4 })
    btnReset.MouseButton1Click:Connect(function()
        Perf.resetAll()
        saveConfig()
        task.delay(0.3, renderAll)
        log("ok", "pf.restored")
    end)

    ToggleRow(T("pf.auto"), T("pf.auto_d"), function() return cfg.perfAuto end, function(v) cfg.perfAuto = v end)
    ToggleRow(T("pf.white"), T("pf.white_d"), function() return cfg.perfWhite end, function(v) cfg.perfWhite = v; Perf.refreshOverlay() end)

    -- Opciones por nivel
    local sections = { T("pf.sec_l1"), T("pf.sec_l2"), T("pf.sec_l3") }
    local lastLevel = 0
    for _, key in ipairs(Perf.order) do
        local d = Perf.defs[key]
        if d.level ~= lastLevel then
            lastLevel = d.level
            Section(sections[d.level])
        end
        toggles[key] = ToggleRow(T("p." .. key), T("p." .. key .. ".d"),
            function() return Perf.on[key] == true end,
            function(v) Perf.set(key, v) end)
    end

    function pf.refresh()
        liveLbl.Text = T("pf.live", metrics.fps, metrics.ping, metrics.mem)
    end
    pf.refresh()
    return pf
end

---------------------------------------------------------------------
-- Página de monedas: búsqueda y selección por juego
---------------------------------------------------------------------
local MAX_CUR = 8

local function buildCurrency(page, ctx)
    local cu = {}
    local btnScan  = Btn(page, T("cur.scan"), "primary", { Position = UDim2.fromOffset(0, 0), Size = UDim2.fromOffset(124, 30) })
    local btnReset = Btn(page, T("cur.reset"), "soft", { Position = UDim2.fromOffset(130, 0), Size = UDim2.fromOffset(124, 30) })
    local search   = Field(page, T("cur.filter_ph"), UDim2.fromOffset(260, 0), UDim2.fromOffset(308, 30))

    local listCard = Card(page, { Position = UDim2.fromOffset(0, 36), Size = UDim2.fromOffset(568, 208) })
    local header = Lbl(listCard, "", 10, P.Dim, F.Med, { Position = UDim2.fromOffset(12, 6), Size = UDim2.new(1, -24, 0, 14), TextTruncate = Enum.TextTruncate.AtEnd })
    local list = Scroll(listCard, { Position = UDim2.fromOffset(6, 24), Size = UDim2.new(1, -12, 1, -30) })
    List(list, 3)

    local ovRow = Card(page, { Position = UDim2.fromOffset(0, 250), Size = UDim2.fromOffset(568, 44) })
    Lbl(ovRow, T("cur.ov"), 12, P.Text, F.Med, { Position = UDim2.fromOffset(12, 6), Size = UDim2.new(1, -70, 0, 16), TextTruncate = Enum.TextTruncate.AtEnd })
    Lbl(ovRow, T("cur.ov_d"), 10, P.Faint, F.Body, { Position = UDim2.fromOffset(12, 23), Size = UDim2.new(1, -70, 0, 14), TextTruncate = Enum.TextTruncate.AtEnd })
    Switch(ovRow, UDim2.new(1, -12, 0.5, 0), function() return cfg.ovInfo end, function(v) cfg.ovInfo = v; saveConfig() end)

    local valueLbls = {}
    local lastSig
    local rebuild

    local function getProfile()
        local k = currentGameKey()
        return k and cfg.games[k], k
    end

    local function indexOf(g, c)
        for i, x in ipairs(Cur.list(g)) do
            if x.k == c.k and x.p == c.p and (x.a or "") == (c.a or "") then return i end
        end
    end

    function rebuild()
        clearChildren(list)
        valueLbls = {}
        local g = getProfile()
        if not g then
            header.Text = T("cur.noprofile")
            return
        end
        local curL = Cur.list(g)
        header.Text = T("cur.profile", g.name .. (cfg.curOv[currentGameKey() or ""] and " *" or ""), #curL, MAX_CUR)
        local order = 0

        local function addRow(c, selected)
            order = order + 1
            local row = mk("Frame", surf({ Size = UDim2.new(1, 0, 0, 34), LayoutOrder = order, BorderSizePixel = 0, Parent = list }, selected and "Hover" or "Field"))
            corner(row, 6)
            local sw = mk("TextButton", {
                Position = UDim2.fromOffset(6, 9), Size = UDim2.fromOffset(30, 16), Text = "", AutoButtonColor = false,
                BackgroundColor3 = selected and P.Accent or P.Stroke, BackgroundTransparency = selected and 0.05 or 0.4,
                BorderSizePixel = 0, Parent = row,
            })
            corner(sw, 8)
            local knob = mk("Frame", {
                Position = UDim2.fromOffset(selected and 16 or 2, 2), Size = UDim2.fromOffset(12, 12),
                BackgroundColor3 = selected and P.White or P.Dim, BorderSizePixel = 0, Parent = sw,
            })
            corner(knob, 6)
            if validIcon(c.ic) then
                mk("ImageLabel", { Position = UDim2.fromOffset(42, 5), Size = UDim2.fromOffset(24, 24), BackgroundTransparency = 1, Image = c.ic, ScaleType = Enum.ScaleType.Fit, Parent = row })
            else
                Lbl(row, c.em or Perf.fallbackCurrencyEmoji(c.n), 18, P.Accent, F.Bold, { Position = UDim2.fromOffset(42, 4), Size = UDim2.fromOffset(26, 26), TextXAlignment = Enum.TextXAlignment.Center })
            end
            Lbl(row, Perf.currencyDisplayName(c.n), 12, P.Text, F.Med, { Position = UDim2.fromOffset(72, 2), Size = UDim2.new(1, -218, 0, 16), TextTruncate = Enum.TextTruncate.AtEnd })
            Lbl(row, c.n .. "  ·  " .. c.p .. (c.a and ("#" .. c.a) or ""), 9, P.Faint, F.Body, { Position = UDim2.fromOffset(72, 18), Size = UDim2.new(1, -218, 0, 12), TextTruncate = Enum.TextTruncate.AtEnd })
            local val = Lbl(row, "", 12, selected and P.Accent or P.Dim, F.Mono, {
                AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -8, 0.5, 0), Size = UDim2.fromOffset(130, 20),
                TextXAlignment = Enum.TextXAlignment.Right,
            })
            valueLbls[#valueLbls + 1] = { lbl = val, c = c }
            sw.MouseButton1Click:Connect(function()
                local gg = getProfile()
                if not gg then return log("error", "cur.need_profile") end
                local ggL = Cur.list(gg)
                local idx = indexOf(gg, c)
                if idx then
                    table.remove(ggL, idx)
                else
                    if #ggL >= MAX_CUR then return log("warn", "cur.max", MAX_CUR) end
                    table.insert(ggL, { n = c.n, k = c.k, p = c.p, a = c.a, ic = c.ic, em = c.em or Perf.fallbackCurrencyEmoji(c.n) })
                end
                saveConfig()
                lastSig = nil
                rebuild()
            end)
        end

        for _, c in ipairs(curL) do addRow(c, true) end
        local q = search.Text:lower()
        local shown = 0
        for _, c in ipairs(Cur.cands) do
            if not indexOf(g, c) and (q == "" or c.n:lower():find(q, 1, true) or c.p:lower():find(q, 1, true)) then
                addRow(c, false)
                shown = shown + 1
                if shown >= 80 then break end
            end
        end
        if #curL == 0 and #Cur.cands == 0 then
            Lbl(list, T("cur.empty"), 11, P.Faint, F.Body, { Size = UDim2.new(1, 0, 0, 40), LayoutOrder = 1, TextWrapped = true, TextYAlignment = Enum.TextYAlignment.Top })
        end
    end

    function cu.refresh()
        local g, k = getProfile()
        local sig = tostring(k) .. "|" .. Cur.version .. "|" .. search.Text .. "|" .. (g and #Cur.list(g, k) or -1) .. (cfg.curOv[k or ""] and "o" or "") .. "|" .. LANG
        if sig ~= lastSig then
            lastSig = sig
            rebuild()
        end
        for _, e in ipairs(valueLbls) do
            local v = readCurrency(e.c)
            e.lbl.Text = v and fmtNum(v) or "-"
        end
    end

    search:GetPropertyChangedSignal("Text"):Connect(function() cu.refresh() end)

    btnScan.MouseButton1Click:Connect(function()
        if not getProfile() then return log("error", "cur.need_profile") end
        log("info", "cur.scan_run")
        Cur.scan()
    end)

    btnReset.MouseButton1Click:Connect(function()
        Farm.reset()
        log("ok", "cur.reset_done")
    end)

    cu.refresh()
    return cu
end

---------------------------------------------------------------------
-- Página de ajustes
---------------------------------------------------------------------
local function buildExtras(page, ctx)
    local ex = {}
    local order = 0
    local function ord() order = order + 1 return order end

    local function Section(title)
        Lbl(page, title, 10, P.Faint, F.Bold, { Size = UDim2.new(1, 0, 0, 18), LayoutOrder = ord(), TextTruncate = Enum.TextTruncate.AtEnd })
    end

    local function ToggleRow(title, desc, get, set)
        local row = Card(page, { Size = UDim2.new(1, 0, 0, 44), LayoutOrder = ord() })
        Lbl(row, title, 12, P.Text, F.Med, { Position = UDim2.fromOffset(12, 6), Size = UDim2.new(1, -70, 0, 16), TextTruncate = Enum.TextTruncate.AtEnd })
        Lbl(row, desc, 10, P.Faint, F.Body, { Position = UDim2.fromOffset(12, 23), Size = UDim2.new(1, -70, 0, 14), TextTruncate = Enum.TextTruncate.AtEnd })
        Switch(row, UDim2.new(1, -12, 0.5, 0), get, function(v) set(v); saveConfig() end)
    end

    local function StepRow(title, desc, get, set, step, minV, maxV)
        local row = Card(page, { Size = UDim2.new(1, 0, 0, 44), LayoutOrder = ord() })
        Lbl(row, title, 12, P.Text, F.Med, { Position = UDim2.fromOffset(12, 6), Size = UDim2.new(1, -140, 0, 16), TextTruncate = Enum.TextTruncate.AtEnd })
        Lbl(row, desc, 10, P.Faint, F.Body, { Position = UDim2.fromOffset(12, 23), Size = UDim2.new(1, -140, 0, 14), TextTruncate = Enum.TextTruncate.AtEnd })
        local val = Lbl(row, tostring(get()), 13, P.Text, F.Bold, {
            AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -50, 0.5, 0),
            Size = UDim2.fromOffset(40, 20), TextXAlignment = Enum.TextXAlignment.Center,
        })
        local minus = Btn(row, "-", "soft", { AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -96, 0.5, 0), Size = UDim2.fromOffset(28, 26) })
        local plus  = Btn(row, "+", "soft", { AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -12, 0.5, 0), Size = UDim2.fromOffset(28, 26) })
        minus.MouseButton1Click:Connect(function() set(clamp(get() - step, minV, maxV)); val.Text = tostring(get()); saveConfig() end)
        plus.MouseButton1Click:Connect(function() set(clamp(get() + step, minV, maxV)); val.Text = tostring(get()); saveConfig() end)
    end

    local function ChoiceRow(title, desc, items, current, onPick, width)
        local row = Card(page, { Size = UDim2.new(1, 0, 0, 44), LayoutOrder = ord() })
        Lbl(row, title, 12, P.Text, F.Med, { Position = UDim2.fromOffset(12, 6), Size = UDim2.fromOffset(110, 16), TextTruncate = Enum.TextTruncate.AtEnd })
        Lbl(row, desc, 10, P.Faint, F.Body, { Position = UDim2.fromOffset(12, 23), Size = UDim2.fromOffset(110, 14), TextTruncate = Enum.TextTruncate.AtEnd })
        for i, it in ipairs(items) do
            local b = Btn(row, it.label, it.key == current and "primary" or "soft", {
                AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -12 - (#items - i) * (width + 6), 0.5, 0),
                Size = UDim2.fromOffset(width, 26), TextSize = 11,
            })
            b.MouseButton1Click:Connect(function() onPick(it.key) end)
        end
    end


    local function R() Cross.render() end

    -- Fila con un botón de acción y un texto dinámico
    local function ActionRow(title, desc, btnText, onClick)
        local row = Card(page, { Size = UDim2.new(1, 0, 0, 44), LayoutOrder = ord() })
        Lbl(row, title, 12, P.Text, F.Med, { Position = UDim2.fromOffset(12, 6), Size = UDim2.new(1, -140, 0, 16), TextTruncate = Enum.TextTruncate.AtEnd })
        local d = Lbl(row, desc, 10, P.Faint, F.Body, { Position = UDim2.fromOffset(12, 23), Size = UDim2.new(1, -140, 0, 14), TextTruncate = Enum.TextTruncate.AtEnd })
        local b = Btn(row, btnText, "soft", { AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -12, 0.5, 0), Size = UDim2.fromOffset(100, 26), TextSize = 11 })
        b.MouseButton1Click:Connect(function() onClick(b, d) end)
        return b, d
    end

    local function FieldRow(title, ph, get, set)
        local row = Card(page, { Size = UDim2.new(1, 0, 0, 44), LayoutOrder = ord() })
        Lbl(row, title, 12, P.Text, F.Med, { Position = UDim2.fromOffset(12, 14), Size = UDim2.fromOffset(100, 16), TextTruncate = Enum.TextTruncate.AtEnd })
        local box = Field(row, ph, UDim2.new(0, 118, 0.5, -13), UDim2.new(1, -130, 0, 26))
        box.Text = get()
        box.FocusLost:Connect(function()
            set((box.Text:gsub("^%s+", ""):gsub("%s+$", "")))
            box.Text = get()
            saveConfig()
        end)
    end

    local switches = {}
    -- ===== Autoclicker =====
    local ck = cfg.clicker
    Section(T("ex.sec_click"))
    local clickRow = Card(page, { Size = UDim2.new(1, 0, 0, 44), LayoutOrder = ord() })
    Lbl(clickRow, T("ex.click"), 12, P.Text, F.Med, { Position = UDim2.fromOffset(12, 6), Size = UDim2.new(1, -70, 0, 16), TextTruncate = Enum.TextTruncate.AtEnd })
    Lbl(clickRow, T("ex.click_d"), 10, P.Faint, F.Body, { Position = UDim2.fromOffset(12, 23), Size = UDim2.new(1, -70, 0, 14), TextTruncate = Enum.TextTruncate.AtEnd })
    local clickSwitch = Switch(clickRow, UDim2.new(1, -12, 0.5, 0), function() return cfg.clicker.enabled end,
        function(v) Click.toggle(v) end)
    switches[#switches + 1] = clickSwitch

    StepRow(T("ex.cps"), T("ex.cps_d"), function() return ck.cps end, function(v) ck.cps = v end, 5, 5, 200)
    ChoiceRow(T("ex.mode"), T("ex.mode_d"), {
        { key = "mouse", label = T("ex.m_mouse") }, { key = "center", label = T("ex.m_center") },
        { key = "fixed", label = T("ex.m_fixed") }, { key = "points", label = T("ex.m_seq") },
    }, ck.mode, function(key) ck.mode = key; saveConfig(); ctx.rebuild("extras") end, 78)
    ChoiceRow(T("ex.button"), T("ex.button_d"), {
        { key = 1, label = T("ex.b_left") }, { key = 2, label = T("ex.b_right") },
    }, ck.button, function(key) ck.button = key; saveConfig(); ctx.rebuild("extras") end, 78)
    ChoiceRow(T("ex.trigger"), T("ex.trigger_d"), {
        { key = "toggle", label = T("ex.t_toggle") }, { key = "hold", label = T("ex.t_hold") },
    }, ck.trigger, function(key) ck.trigger = key; Click.held = false; saveConfig(); ctx.rebuild("extras") end, 90)
    StepRow(T("ex.stop"), T("ex.stop_d"), function() return ck.stopMin end, function(v) ck.stopMin = v end, 5, 0, 720)
    ActionRow(T("ex.key"), T("ex.key_d"), ck.key, function(b)
        Click.capKey = "clicker"
        b.Text = T("ex.key_press")
        Click.cb.clicker = function() b.Text = cfg.clicker.key end
        task.delay(8, function() if Click.capKey == "clicker" then Click.capKey = nil; b.Text = cfg.clicker.key end end)
    end)
    local ptText = function()
        return (ck.x and ck.y) and string.format("%d, %d", ck.x, ck.y) or T("ex.point_none")
    end
    ActionRow(T("ex.point"), ptText(), T("ex.point_btn"), function(b, d)
        Click.capPos = true
        d.Text = T("ex.point_wait")
        Click.onPoint = function() d.Text = ptText() end
        task.delay(15, function() if Click.capPos then Click.capPos = false; d.Text = ptText() end end)
    end)
    ActionRow(T("ex.pts"), T("ex.pts_d", #ck.points), T("ex.pts_add"), function(b, d)
        if #ck.points >= 8 then return end
        Click.capPos = "add"
        d.Text = T("ex.point_wait")
        Click.onPoint = function() d.Text = T("ex.pts_d", #ck.points) end
        task.delay(15, function() if Click.capPos == "add" then Click.capPos = false; d.Text = T("ex.pts_d", #ck.points) end end)
    end)
    ActionRow(T("ex.pts_c"), T("ex.pts_c_d"), T("ex.pts_c_btn"), function()
        for i = #ck.points, 1, -1 do ck.points[i] = nil end
        Click.pidx = 0
        saveConfig()
        ctx.rebuild("extras")
    end)
    ToggleRow(T("ex.humanize"), T("ex.humanize_d"), function() return ck.humanize end, function(v) ck.humanize = v end)
    ToggleRow(T("ex.pauseui"), T("ex.pauseui_d"), function() return ck.pauseOnUi end, function(v) ck.pauseOnUi = v end)

    -- ===== Anti-AFK activo =====
    local af = cfg.afkActive
    Section(T("ex.sec_afk"))
    ToggleRow(T("ex.afk"), T("ex.afk_d"), function() return af.enabled end, function(v) af.enabled = v end)
    StepRow(T("ex.afk_every"), T("ex.afk_every_d"), function() return af.every end, function(v) af.every = v end, 15, 15, 300)
    ToggleRow(T("ex.afk_jump"), T("ex.afk_jump_d"), function() return af.jump end, function(v) af.jump = v end)

    -- ===== Tecla automática =====
    local ak = cfg.autokey
    Section(T("ex.sec_key"))
    local akRow = Card(page, { Size = UDim2.new(1, 0, 0, 44), LayoutOrder = ord() })
    Lbl(akRow, T("ex.ak"), 12, P.Text, F.Med, { Position = UDim2.fromOffset(12, 6), Size = UDim2.new(1, -70, 0, 16), TextTruncate = Enum.TextTruncate.AtEnd })
    Lbl(akRow, T("ex.ak_d"), 10, P.Faint, F.Body, { Position = UDim2.fromOffset(12, 23), Size = UDim2.new(1, -70, 0, 14), TextTruncate = Enum.TextTruncate.AtEnd })
    switches[#switches + 1] = Switch(akRow, UDim2.new(1, -12, 0.5, 0), function() return cfg.autokey.enabled end,
        function(v) Extra.toggleKey(v) end)
    ActionRow(T("ex.ak_key"), T("ex.ak_key_d"), ak.key, function(b)
        Click.capKey = "akKey"
        b.Text = T("ex.key_press")
        Click.cb.akKey = function() b.Text = cfg.autokey.key end
        task.delay(8, function() if Click.capKey == "akKey" then Click.capKey = nil; b.Text = cfg.autokey.key end end)
    end)
    ActionRow(T("ex.ak_tog"), T("ex.ak_tog_d"), ak.toggleKey, function(b)
        Click.capKey = "akToggle"
        b.Text = T("ex.key_press")
        Click.cb.akToggle = function() b.Text = cfg.autokey.toggleKey end
        task.delay(8, function() if Click.capKey == "akToggle" then Click.capKey = nil; b.Text = cfg.autokey.toggleKey end end)
    end)
    StepRow(T("ex.ak_ms"), T("ex.ak_ms_d"), function() return ak.ms end, function(v) ak.ms = v end, 100, 100, 10000)

    -- ===== Movimiento =====
    local mv = cfg.move
    Section(T("ex.sec_move"))
    ToggleRow(T("ex.only"), T("ex.only_d"), function() return mv.only end, function(v) mv.only = v; Extra.moveT = nil end)
    ToggleRow(T("ex.here"), T("ex.here_d"),
        function() return mv.allow[Extra.gameKey()] == true end,
        function(v) mv.allow[Extra.gameKey()] = v or nil; Extra.moveT = nil end)
    ToggleRow(T("ex.speed"), T("ex.speed_d"), function() return mv.speed.enabled end, function(v) mv.speed.enabled = v end)
    StepRow(T("ex.speed_v"), T("ex.speed_v_d"), function() return mv.speed.value end, function(v) mv.speed.value = v end, 4, 8, 300)
    ToggleRow(T("ex.jump"), T("ex.jump_d"), function() return mv.jump.enabled end, function(v) mv.jump.enabled = v end)
    StepRow(T("ex.jump_v"), T("ex.jump_v_d"), function() return mv.jump.value end, function(v) mv.jump.value = v end, 5, 20, 300)
    ToggleRow(T("ex.zoom"), T("ex.zoom_d"), function() return mv.zoom.enabled end, function(v) mv.zoom.enabled = v end)
    StepRow(T("ex.zoom_v"), T("ex.zoom_v_d"), function() return mv.zoom.max end, function(v) mv.zoom.max = v end, 100, 100, 10000)
    ToggleRow(T("ex.tp"), T("ex.tp_d"), function() return mv.tp.enabled end, function(v) mv.tp.enabled = v end)
    ChoiceRow(T("ex.tp_mode"), T("ex.tp_mode_d"), {
        { key = "tap", label = T("ex.tp_tap") }, { key = "ctrl", label = T("ex.tp_ctrl") },
    }, mv.tp.mode, function(key) mv.tp.mode = key; saveConfig(); ctx.rebuild("extras") end, 90)

    -- ===== Posición guardada =====
    Section(T("ex.sec_pos"))
    local function posText()
        local sp = mv.pos[tostring(game.PlaceId)]
        return sp and string.format("%d, %d, %d", sp.x, sp.y, sp.z) or T("ex.pos_none")
    end
    ActionRow(T("ex.pos_save"), posText(), T("ex.pos_btn_save"), function(b, d)
        if Extra.savePos() then d.Text = posText() end
    end)
    ActionRow(T("ex.pos_go"), posText(), T("ex.pos_btn_go"), function() Extra.goPos() end)
    ToggleRow(T("ex.pos_back"), T("ex.pos_back_d"), function() return mv.back end, function(v) mv.back = v end)

    -- ===== Cámara =====
    local cm = cfg.camera
    Section(T("ex.sec_cam"))
    ToggleRow(T("ex.fov"), T("ex.fov_d"), function() return cm.enabled end, function(v) cm.enabled = v end)
    StepRow(T("ex.fov_v"), T("ex.fov_v_d"), function() return cm.fov end, function(v) cm.fov = v end, 5, 30, 120)

    -- ===== HUD =====
    local hd = cfg.hud
    Section(T("ex.sec_hud"))
    ToggleRow(T("ex.hud"), T("ex.hud_d"), function() return hd.enabled end, function(v) hd.enabled = v end)
    ChoiceRow(T("ex.hud_c"), T("ex.hud_c_d"), {
        { key = "tl", label = T("ex.c_tl") }, { key = "tr", label = T("ex.c_tr") },
        { key = "bl", label = T("ex.c_bl") }, { key = "br", label = T("ex.c_br") },
    }, hd.corner, function(key) hd.corner = key; saveConfig(); ctx.rebuild("extras") end, 84)
    StepRow(T("ex.hud_o"), T("ex.hud_o_d"), function() return hd.opacity end, function(v) hd.opacity = v end, 10, 20, 100)

    -- ===== Meta de monedas =====
    local gl = cfg.goal
    Section(T("ex.sec_goal"))
    ToggleRow(T("ex.goal"), T("ex.goal_d"), function() return gl.enabled end, function(v) gl.enabled = v end)
    FieldRow(T("ex.goal_c"), T("ex.goal_c_ph"), function() return gl.currency end, function(v) gl.currency = v:sub(1, 40) end)
    FieldRow(T("ex.goal_t"), T("ex.goal_t_ph"),
        function() return gl.target > 0 and string.format("%.0f", gl.target) or "" end,
        function(v) gl.target = Extra.parseAmount(v) or gl.target end)
    ToggleRow(T("ex.goal_s"), T("ex.goal_s_d"), function() return gl.stop end, function(v) gl.stop = v end)

    -- ===== Ventana =====
    Section(T("ex.sec_win"))
    ActionRow(T("ex.uikey"), T("ex.uikey_d"), cfg.uiKey, function(b)
        Click.capKey = "uiKey"
        b.Text = T("ex.key_press")
        Click.cb.uiKey = function() b.Text = cfg.uiKey end
        task.delay(8, function() if Click.capKey == "uiKey" then Click.capKey = nil; b.Text = cfg.uiKey end end)
    end)

    -- ===== Mira =====
    local ch = cfg.crosshair
    Section(T("ex.sec_cross"))
    ToggleRow(T("ex.cross"), T("ex.cross_d"), function() return ch.enabled end, function(v) ch.enabled = v; R() end)
    ChoiceRow(T("ex.style"), T("ex.style_d"), {
        { key = "cross", label = T("cx.s_cross") }, { key = "crossdot", label = T("cx.s_crossdot") },
        { key = "dot", label = T("cx.s_dot") }, { key = "circle", label = T("cx.s_circle") },
    }, ch.style, function(key) ch.style = key; saveConfig(); R(); ctx.rebuild("extras") end, 74)
    ChoiceRow(T("ex.style2"), T("ex.style2_d"), {
        { key = "tshape", label = T("cx.s_tshape") }, { key = "x", label = T("cx.s_x") }, { key = "square", label = T("cx.s_square") },
    }, ch.style, function(key) ch.style = key; saveConfig(); R(); ctx.rebuild("extras") end, 74)
    ToggleRow(T("ex.pulse"), T("ex.pulse_d"), function() return ch.pulse end, function(v) ch.pulse = v end)

    -- Colores rápidos y código propio
    local swRow = Card(page, { Size = UDim2.new(1, 0, 0, 44), LayoutOrder = ord() })
    Lbl(swRow, T("ex.color"), 12, P.Text, F.Med, { Position = UDim2.fromOffset(12, 14), Size = UDim2.fromOffset(100, 16) })
    local colors = { "#00FF66", "#FF3B30", "#00E5FF", "#FFFFFF", "#FFD60A", "#FF4FD8" }
    for i, hex in ipairs(colors) do
        local b = mk("TextButton", {
            AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -12 - (#colors - i) * 34, 0.5, 0),
            Size = UDim2.fromOffset(28, 26), Text = "", AutoButtonColor = false, BorderSizePixel = 0,
            BackgroundColor3 = Color3.fromHex(hex), Parent = swRow,
        })
        corner(b, 8)
        stroke(b, Color3.new(0, 0, 0), 0.6)
        b.MouseButton1Click:Connect(function() ch.color = hex; saveConfig(); R() end)
    end
    FieldRow(T("ex.color"), T("ex.hex"), function() return ch.color end, function(v)
        local h = v:match("^#?(%x%x%x%x%x%x)$")
        if h then ch.color = "#" .. h:upper() end
        R()
    end)

    StepRow(T("ex.size"), T("ex.size_d"), function() return ch.size end, function(v) ch.size = v; R() end, 1, 2, 80)
    StepRow(T("ex.thick"), T("ex.thick_d"), function() return ch.thickness end, function(v) ch.thickness = v; R() end, 1, 1, 8)
    StepRow(T("ex.gap"), T("ex.gap_d"), function() return ch.gap end, function(v) ch.gap = v; R() end, 1, 0, 40)
    StepRow(T("ex.dot"), T("ex.dot_d"), function() return ch.dotSize end, function(v) ch.dotSize = v; R() end, 1, 0, 12)
    StepRow(T("ex.opacity"), T("ex.opacity_d"), function() return ch.opacity end, function(v) ch.opacity = v; R() end, 10, 10, 100)
    ToggleRow(T("ex.outline"), T("ex.outline_d"), function() return ch.outline end, function(v) ch.outline = v; R() end)
    StepRow(T("ex.ox"), T("ex.ox_d"), function() return ch.ox end, function(v) ch.ox = v; R() end, 1, -300, 300)
    StepRow(T("ex.oy"), T("ex.oy_d"), function() return ch.oy end, function(v) ch.oy = v; R() end, 1, -300, 300)
    ToggleRow(T("ex.locked"), T("ex.locked_d"), function() return ch.lockedOnly end, function(v) ch.lockedOnly = v end)
    ToggleRow(T("ex.hidecur"), T("ex.hidecur_d"), function() return ch.hideCursor end, function(v) ch.hideCursor = v end)

    -- Mantiene el interruptor del autoclicker al día cuando se cambia con la tecla
    function ex.refresh()
        for _, sw in ipairs(switches) do sw.render() end
    end
    return ex
end

local function buildSettings(page, ctx)
    local st = {}
    local order = 0
    local function ord() order = order + 1 return order end

    local function Section(title)
        Lbl(page, title, 10, P.Faint, F.Bold, { Size = UDim2.new(1, 0, 0, 18), LayoutOrder = ord(), TextTruncate = Enum.TextTruncate.AtEnd })
    end

    local function ToggleRow(title, desc, get, set)
        local row = Card(page, { Size = UDim2.new(1, 0, 0, 44), LayoutOrder = ord() })
        Lbl(row, title, 12, P.Text, F.Med, { Position = UDim2.fromOffset(12, 6), Size = UDim2.new(1, -70, 0, 16), TextTruncate = Enum.TextTruncate.AtEnd })
        Lbl(row, desc, 10, P.Faint, F.Body, { Position = UDim2.fromOffset(12, 23), Size = UDim2.new(1, -70, 0, 14), TextTruncate = Enum.TextTruncate.AtEnd })
        Switch(row, UDim2.new(1, -12, 0.5, 0), get, function(v) set(v); saveConfig() end)
    end

    local function StepRow(title, desc, get, set, step, minV, maxV)
        local row = Card(page, { Size = UDim2.new(1, 0, 0, 44), LayoutOrder = ord() })
        Lbl(row, title, 12, P.Text, F.Med, { Position = UDim2.fromOffset(12, 6), Size = UDim2.new(1, -140, 0, 16), TextTruncate = Enum.TextTruncate.AtEnd })
        Lbl(row, desc, 10, P.Faint, F.Body, { Position = UDim2.fromOffset(12, 23), Size = UDim2.new(1, -140, 0, 14), TextTruncate = Enum.TextTruncate.AtEnd })
        local val = Lbl(row, tostring(get()), 13, P.Text, F.Bold, {
            AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -50, 0.5, 0),
            Size = UDim2.fromOffset(40, 20), TextXAlignment = Enum.TextXAlignment.Center,
        })
        local minus = Btn(row, "-", "soft", { AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -96, 0.5, 0), Size = UDim2.fromOffset(28, 26) })
        local plus  = Btn(row, "+", "soft", { AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -12, 0.5, 0), Size = UDim2.fromOffset(28, 26) })
        minus.MouseButton1Click:Connect(function() set(clamp(get() - step, minV, maxV)); val.Text = tostring(get()); saveConfig() end)
        plus.MouseButton1Click:Connect(function() set(clamp(get() + step, minV, maxV)); val.Text = tostring(get()); saveConfig() end)
    end

    local function ChoiceRow(title, desc, items, current, onPick, width)
        local row = Card(page, { Size = UDim2.new(1, 0, 0, 44), LayoutOrder = ord() })
        Lbl(row, title, 12, P.Text, F.Med, { Position = UDim2.fromOffset(12, 6), Size = UDim2.fromOffset(110, 16), TextTruncate = Enum.TextTruncate.AtEnd })
        Lbl(row, desc, 10, P.Faint, F.Body, { Position = UDim2.fromOffset(12, 23), Size = UDim2.fromOffset(110, 14), TextTruncate = Enum.TextTruncate.AtEnd })
        for i, it in ipairs(items) do
            local b = Btn(row, it.label, it.key == current and "primary" or "soft", {
                AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -12 - (#items - i) * (width + 6), 0.5, 0),
                Size = UDim2.fromOffset(width, 26), TextSize = 11,
            })
            b.MouseButton1Click:Connect(function() onPick(it.key) end)
        end
    end

    Section(T("set.sec_look"))
    local themeItems = {}
    for _, key in ipairs(THEME_ORDER) do themeItems[#themeItems + 1] = { key = key, label = T("th." .. key) } end
    ChoiceRow(T("set.theme"), T("set.instant"), themeItems, cfg.theme, function(key)
        if cfg.theme ~= key then
            cfg.theme = key
            saveConfig()
            ctx.rebuild("settings")
        end
    end, 76)
    ToggleRow(T("set.blur"), T("set.blur_d"),
        function() return cfg.blur end, function(v) cfg.blur = v; ctx.updateBlur() end)
    ToggleRow(T("set.minimize"), T("set.minimize_d"),
        function() return cfg.autoMinimize end, function(v) cfg.autoMinimize = v end)

    Section(T("set.sec_lang"))
    local langItems = {}
    for _, code in ipairs(LANGS) do langItems[#langItems + 1] = { key = code, label = LANG_NAMES[code] } end
    ChoiceRow(T("set.lang"), T("set.instant"), langItems, LANG, function(code)
        if code ~= LANG then
            cfg.lang = code
            setLang(code)
            saveConfig()
            ctx.rebuild("settings")
        end
    end, 76)

    Section(T("set.sec_priv"))
    ToggleRow(T("set.censor"), T("set.censor_d"),
        function() return cfg.censor end, function(v) cfg.censor = v; if ctx.home then ctx.home.applyName() end end)

    Section(T("set.sec_auto"))
    ToggleRow(T("set.autorun"), T("set.autorun_d"),
        function() return cfg.autorun end, function(v) cfg.autorun = v end)
    ToggleRow(T("set.persist"), T("set.persist_d"),
        function() return cfg.persist end, function(v) cfg.persist = v end)
    ToggleRow(T("set.waitchar"), T("set.waitchar_d"),
        function() return cfg.waitChar end, function(v) cfg.waitChar = v end)
    ToggleRow(T("set.cache"), T("set.cache_d"),
        function() return cfg.useCache end, function(v) cfg.useCache = v end)
    ToggleRow(T("set.byuni"), T("set.byuni_d"),
        function() return cfg.byUniverse end, function(v) cfg.byUniverse = v end)

    Section(T("set.sec_compat"))
    ToggleRow(T("set.compat"), T("set.compat_d"),
        function() return cfg.compat end, function(v)
            cfg.compat = v
            if v then pcall(applyShims) end
        end)

    Section(T("set.sec_rejoin"))
    ToggleRow(T("set.rj_dc"), T("set.rj_dc_d"),
        function() return cfg.rejoin.onDisconnect end, function(v) cfg.rejoin.onDisconnect = v end)
    ToggleRow(T("set.rj_fail"), T("set.rj_fail_d"),
        function() return cfg.rejoin.onExecFail end, function(v) cfg.rejoin.onExecFail = v end)
    ToggleRow(T("set.rj_same"), T("set.rj_same_d"),
        function() return cfg.rejoin.sameServer end, function(v) cfg.rejoin.sameServer = v end)
    StepRow(T("set.rj_delay"), T("set.rj_delay_d"),
        function() return cfg.rejoin.delay end, function(v) cfg.rejoin.delay = v end, 1, 0, 120)
    StepRow(T("set.rj_max"), T("set.rj_max_d"),
        function() return cfg.rejoin.maxTries end, function(v) cfg.rejoin.maxTries = v end, 1, 1, 50)

    local function FieldRow(title, ph, get, set)
        local row = Card(page, { Size = UDim2.new(1, 0, 0, 44), LayoutOrder = ord() })
        Lbl(row, title, 12, P.Text, F.Med, { Position = UDim2.fromOffset(12, 14), Size = UDim2.fromOffset(100, 16), TextTruncate = Enum.TextTruncate.AtEnd })
        local box = Field(row, ph, UDim2.new(0, 118, 0.5, -13), UDim2.new(1, -130, 0, 26))
        box.Text = get()
        box.FocusLost:Connect(function()
            set((box.Text:gsub("^%s+", ""):gsub("%s+$", "")))
            saveConfig()
        end)
    end

    Section(T("set.sec_adv"))
    ToggleRow(T("set.afk"), T("set.afk_d"),
        function() return cfg.antiAfk end, function(v) cfg.antiAfk = v end)
    ToggleRow(T("set.ext"), T("set.ext_d"),
        function() return cfg.detectExternal end, function(v) cfg.detectExternal = v end)
    ToggleRow(T("set.fuse"), T("set.fuse_d"),
        function() return cfg.fuse.enabled end, function(v) cfg.fuse.enabled = v end)
    StepRow(T("set.fuse_n"), T("set.fuse_n_d"),
        function() return cfg.fuse.max end, function(v) cfg.fuse.max = v end, 1, 1, 20)
    StepRow(T("set.fuse_h"), T("set.fuse_h_d"),
        function() return cfg.fuse.hours end, function(v) cfg.fuse.hours = v end, 1, 1, 48)
    ToggleRow(T("set.freeze"), T("set.freeze_d"),
        function() return cfg.freeze.enabled end, function(v) cfg.freeze.enabled = v end)
    StepRow(T("set.freeze_m"), T("set.freeze_m_d"),
        function() return cfg.freeze.minutes end, function(v) cfg.freeze.minutes = v end, 1, 1, 60)
    StepRow(T("set.freeze_f"), T("set.freeze_f_d"),
        function() return cfg.freeze.fps end, function(v) cfg.freeze.fps = v end, 1, 0, 30)
    StepRow(T("set.freeze_mem"), T("set.freeze_mem_d"),
        function() return cfg.freeze.mem end, function(v) cfg.freeze.mem = v end, 250, 0, 16000)
    ToggleRow(T("set.sched"), T("set.sched_d"),
        function() return cfg.schedule.enabled end, function(v) cfg.schedule.enabled = v end)
    StepRow(T("set.sched_h"), T("set.sched_h_d"),
        function() return cfg.schedule.hours end, function(v) cfg.schedule.hours = v end, 0.5, 0.5, 48)

    Section(T("set.sec_hook"))
    ToggleRow(T("set.hook"), T("set.hook_d"),
        function() return cfg.webhook.enabled end, function(v) cfg.webhook.enabled = v end)
    ToggleRow(T("set.hook_fail"), T("set.hook_fail_d"),
        function() return cfg.webhook.fail end, function(v) cfg.webhook.fail = v end)
    ToggleRow(T("set.hook_limit"), T("set.hook_limit_d"),
        function() return cfg.webhook.limit end, function(v) cfg.webhook.limit = v end)
    ToggleRow(T("set.hook_dc"), T("set.hook_dc_d"),
        function() return cfg.webhook.dc end, function(v) cfg.webhook.dc = v end)
    FieldRow(T("set.hook_l"), T("set.hook_url"),
        function() return cfg.webhook.url end, function(v) cfg.webhook.url = v end)
    FieldRow(T("set.label"), T("set.label_ph"),
        function() return cfg.label end, function(v) cfg.label = v:sub(1, 24) end)
    StepRow(T("set.report"), T("set.report_d"),
        function() return cfg.webhook.report end, function(v) cfg.webhook.report = v end, 5, 0, 1440)

    Section(T("set.sec_acct"))
    ToggleRow(T("set.curov"), T("set.curov_d"),
        function() local k = currentGameKey(); return k ~= nil and cfg.curOv[k] ~= nil end,
        function(v)
            local k = currentGameKey()
            local g = k and cfg.games[k]
            if not g then return log("error", "cur.need_profile") end
            if v then
                if not cfg.curOv[k] then
                    local copy = {}
                    for _, c in ipairs(g.cur or {}) do
                        copy[#copy + 1] = { n = c.n, k = c.k, p = c.p, a = c.a, ic = c.ic, em = c.em }
                    end
                    cfg.curOv[k] = copy
                end
            else
                cfg.curOv[k] = nil
            end
        end)
    do
        local row = Card(page, { Size = UDim2.new(1, 0, 0, 34), LayoutOrder = ord() })
        Lbl(row, T("set.acct_info", ACCOUNT_ID), 11, P.Dim, F.Med, {
            Position = UDim2.fromOffset(12, 0), Size = UDim2.new(1, -24, 1, 0),
            TextTruncate = Enum.TextTruncate.AtEnd, TextYAlignment = Enum.TextYAlignment.Center,
        })
    end

    Section(T("set.sec_tools"))
    local toolsRow = mk("Frame", { Size = UDim2.new(1, 0, 0, 102), BackgroundTransparency = 1, LayoutOrder = ord(), Parent = page })
    mk("UIGridLayout", { CellSize = UDim2.fromOffset(104, 30), CellPadding = UDim2.fromOffset(6, 6), SortOrder = Enum.SortOrder.LayoutOrder, Parent = toolsRow })
    local btnRejoinNow = Btn(toolsRow, T("tool.rejoin"), "soft", { LayoutOrder = 1 })
    local btnDiag      = Btn(toolsRow, T("tool.diag"), "soft", { LayoutOrder = 2 })
    local btnCopyLog   = Btn(toolsRow, T("tool.copylog"), "soft", { LayoutOrder = 3 })
    local btnExport    = Btn(toolsRow, T("tool.export"), "soft", { LayoutOrder = 4 })
    local btnImport    = Btn(toolsRow, T("tool.import"), "soft", { LayoutOrder = 5 })
    local btnResetSt   = Btn(toolsRow, T("tool.resetstats"), "soft", { LayoutOrder = 6 })
    local btnHookTest  = Btn(toolsRow, T("tool.hooktest"), "soft", { LayoutOrder = 7 })
    local btnSaveLog   = Btn(toolsRow, T("tool.savelog"), "soft", { LayoutOrder = 8 })

    Section(T("set.sec_log"))
    local logBox = Card(page, { Size = UDim2.new(1, 0, 0, 130), LayoutOrder = ord() })
    local logScroll = Scroll(logBox, { Size = UDim2.new(1, -12, 1, -12), Position = UDim2.fromOffset(6, 6) })
    local logText = mk("TextLabel", {
        Size = UDim2.new(1, -6, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1,
        Text = "", TextWrapped = true, TextXAlignment = Enum.TextXAlignment.Left,
        TextYAlignment = Enum.TextYAlignment.Top, FontFace = F.Mono, TextSize = 10,
        TextColor3 = P.Dim, Parent = logScroll,
    })

    function st.refreshLog()
        local from = math.max(1, #fullLog - 59)
        logText.Text = table.concat(fullLog, "\n", from)
        task.defer(function() logScroll.CanvasPosition = Vector2.new(0, 1e6) end)
    end

    btnRejoinNow.MouseButton1Click:Connect(function() scheduleRejoin(T("e.reason_manual"), true) end)

    btnDiag.MouseButton1Click:Connect(function()
        local okL, missL = {}, {}
        for _, n in ipairs(NEEDS) do
            if lookup(n) ~= nil then okL[#okL + 1] = n else missL[#missL + 1] = n end
        end
        log("info", "tl.exec", ctx.execName)
        log("info", "tl.supported", #okL > 0 and table.concat(okL, ", ") or T("tl.none"))
        log(#missL > 0 and "warn" or "ok", "tl.missing", #missL > 0 and table.concat(missL, ", ") or T("tl.none"))
        local sp = findSelf()
        log("info", "tl.self", sp or T("tl.self_none"))
    end)

    btnCopyLog.MouseButton1Click:Connect(function()
        local ok = pcall(function() setclipboard(table.concat(fullLog, "\n")) end)
        if ok then log("ok", "tl.copied", #fullLog)
        else log("error", "tl.noclip") end
    end)

    btnExport.MouseButton1Click:Connect(function()
        local json = HttpService:JSONEncode(cfg)
        local copied = pcall(function() setclipboard(json) end)
        local saved = writefile and pcall(function() writefile(BACKUP, json) end)
        if copied and saved then log("ok", "tl.exp_both", BACKUP)
        elseif copied then log("ok", "tl.exp_clip")
        elseif saved then log("ok", "tl.exp_file", BACKUP)
        else log("error", "tl.exp_fail") end
    end)

    btnImport.MouseButton1Click:Connect(function()
        if not (isfile and readfile and isfile(BACKUP)) then
            return log("error", "tl.imp_nofile", BACKUP)
        end
        local ok, data = pcall(function() return HttpService:JSONDecode(readfile(BACKUP)) end)
        if not ok or type(data) ~= "table" then return log("error", "tl.imp_bad") end
        local imp, n = sanitize(data), 0
        pcall(CfgIO.refresh) -- primero lo que otra cuenta haya agregado, para no pisarlo
        for id, g in pairs(imp.games) do cfg.games[id] = g; n = n + 1 end
        saveConfig()
        log("ok", "tl.imp_ok", n)
        ctx.rebuild("scripts")
    end)

    btnHookTest.MouseButton1Click:Connect(function()
        if cfg.webhook.url == "" or not Hook.send(Hook.label() .. ": " .. T("wh.test")) then
            return log("error", "tl.hook_off")
        end
        log("ok", "tl.hook_sent")
    end)

    btnSaveLog.MouseButton1Click:Connect(function()
        local path = GUARD_DIR .. "/log_" .. ACCOUNT_ID .. ".txt"
        local ok = writefile and pcall(function()
            if makefolder and isfolder and not isfolder(GUARD_DIR) then makefolder(GUARD_DIR) end
            writefile(path, table.concat(fullLog, "\n"))
        end)
        if ok then log("ok", "tl.log_saved", path) else log("error", "tl.log_fail") end
    end)

    btnResetSt.MouseButton1Click:Connect(function()
        stats.runs, stats.ok, stats.fail, stats.retries, stats.rejoins = 0, 0, 0, 0, 0
        for k in pairs(cfg.sstats) do cfg.sstats[k] = nil end
        local gd = guardLoad()
        gd.n = 0
        guardSave(gd)
        saveConfig()
        log("ok", "tl.stats_reset")
    end)

    return st
end

---------------------------------------------------------------------
-- Ventana principal
---------------------------------------------------------------------
local buildUI

local function rebuild(tab)
    closeUI()
    task.defer(function()
        if alive() then buildUI(tab) end
    end)
end

buildUI = function(startTab)
    applyTheme(cfg.theme)
    local ctx = { rebuild = rebuild }

    local gui = mk("ScreenGui", {
        Name = "MultiLoaderUI", ResetOnSpawn = false, IgnoreGuiInset = true,
        DisplayOrder = 10000, ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
    })
    parentGui(gui)
    curGui = gui

    local function connect(signal, fn)
        local c = signal:Connect(fn)
        table.insert(conns, c)
        return c
    end

    local W, H = 600, 448
    local card = mk("Frame", surf({
        Size = UDim2.fromOffset(W, H), AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.fromScale(0.5, 0.5), BorderSizePixel = 0, Active = true, Parent = gui,
    }, "Bg"))
    corner(card, 12)
    stroke(card, P.Stroke, P.glassy and 0.45 or P.StrokeT)
    ctx.card = card

    if P.glassy then
        -- Brillo diagonal que da el aspecto de vidrio
        mk("UIGradient", {
            Rotation = 55,
            Color = ColorSequence.new(Color3.fromRGB(52, 104, 136), Color3.fromRGB(8, 20, 34)),
            Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0), NumberSequenceKeypoint.new(1, 0.22) }),
            Parent = card,
        })
    end
    if P.watermark then
        local wm = mk("CanvasGroup", {
            AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.52),
            Size = UDim2.fromOffset(300, 300), BackgroundTransparency = 1, GroupTransparency = 0.88, Parent = card,
        })
        Logo(wm, 300)
    end

    -- Escala automática para pantallas pequeñas
    local uiScale = mk("UIScale", { Parent = card })
    local function updateScale()
        local cam = workspace.CurrentCamera
        local v = (cam and cam.ViewportSize) or Vector2.new(1280, 720)
        uiScale.Scale = clamp(math.min(v.X / (W + 20), v.Y / (H + 20)), 0.5, 1)
    end
    updateScale()
    do
        local cam = workspace.CurrentCamera
        if cam then connect(cam:GetPropertyChangedSignal("ViewportSize"), updateScale) end
    end

    -- Botón flotante para reabrir (con indicador de estado)
    local fab = mk("TextButton", {
        Text = "", Size = UDim2.fromOffset(46, 46), Position = UDim2.fromOffset(12, 72),
        BackgroundTransparency = 1, Visible = false, Parent = gui,
    })
    Logo(fab, 46)
    local fabDot = mk("Frame", {
        Position = UDim2.fromOffset(34, 34), Size = UDim2.fromOffset(12, 12),
        BackgroundColor3 = P.Dim, BorderSizePixel = 0, Parent = fab,
    })
    corner(fabDot, 6)
    stroke(fabDot, Color3.new(0, 0, 0), 0.5)

    -- Cabecera con FPS y ping en la esquina derecha
    local header = mk("Frame", { Size = UDim2.new(1, 0, 0, 56), BackgroundTransparency = 1, Parent = card })
    Logo(header, 34, { Position = UDim2.fromOffset(16, 11) })
    Lbl(header, "MultiLoader", 15, P.Text, F.Bold, { Position = UDim2.fromOffset(60, 10), Size = UDim2.fromOffset(160, 18) })
    local execName = "Executor"
    pcall(function()
        local id = lookup("identifyexecutor")
        if type(id) == "function" then
            local a, b = id()
            if a then execName = tostring(a) .. (b and (" " .. tostring(b)) or "") end
        end
    end)
    ctx.execName = execName
    Lbl(header, "v6.4  -  " .. execName, 11, P.Faint, F.Med, {
        Position = UDim2.fromOffset(60, 30), Size = UDim2.fromOffset(190, 14), TextTruncate = Enum.TextTruncate.AtEnd,
    })
    local metricsLbl = Lbl(header, "", 11, P.Dim, F.Mono, {
        AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -84, 0, 10), Size = UDim2.fromOffset(250, 36),
        TextXAlignment = Enum.TextXAlignment.Right, TextYAlignment = Enum.TextYAlignment.Top, RichText = true,
    })
    local btnClose = Btn(header, "×", "ghost", { AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -12, 0, 12), Size = UDim2.fromOffset(30, 30), TextSize = 18 })
    local btnHide  = Btn(header, "–", "ghost", { AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -46, 0, 12), Size = UDim2.fromOffset(30, 30), TextSize = 16 })

    local function paintMetrics()
        local fc = metrics.fps >= 50 and P.Good or (metrics.fps >= 30 and P.Warn or P.Bad)
        local pc = metrics.ping < 100 and P.Good or (metrics.ping < 250 and P.Warn or P.Bad)
        metricsLbl.Text = ('<font color="#%s">%d FPS</font>  <font color="#%s">%d ms</font>\n%d MB  %s'):format(
            hex(fc), metrics.fps, hex(pc), metrics.ping, metrics.mem, fmtTime(os.clock() - SESSION_T0))
    end

    do
        -- Arrastre usando solo valores de escala (independiente del UIScale)
        local dragging, dragStart, startPos
        connect(header.InputBegan, function(i)
            if i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch then
                dragging, dragStart, startPos = true, i.Position, card.Position
                i.Changed:Connect(function()
                    if i.UserInputState == Enum.UserInputState.End then dragging = false end
                end)
            end
        end)
        connect(UIS.InputChanged, function(i)
            if dragging and (i.UserInputType == Enum.UserInputType.MouseMovement or i.UserInputType == Enum.UserInputType.Touch) then
                local d = i.Position - dragStart
                local vs = gui.AbsoluteSize
                if vs.X > 0 and vs.Y > 0 then
                    card.Position = UDim2.new(
                        clamp(startPos.X.Scale + d.X / vs.X, 0.05, 0.95), 0,
                        clamp(startPos.Y.Scale + d.Y / vs.Y, 0.05, 0.95), 0)
                end
            end
        end)
    end

    -- Pestañas
    local tabsRow = mk("Frame", { Position = UDim2.fromOffset(16, 56), Size = UDim2.new(1, -32, 0, 30), BackgroundTransparency = 1, Parent = card })
    List(tabsRow, 6, true)
    local tabs = {}
    local function Tab(key, text, order)
        local b = mk("TextButton", surf({
            Size = UDim2.fromOffset(88, 28), Text = text, AutoButtonColor = false, BorderSizePixel = 0,
            FontFace = F.Med, TextSize = 12, TextColor3 = P.Dim, LayoutOrder = order, Parent = tabsRow,
        }, "Field"))
        corner(b, 8)
        tabs[key] = b
        return b
    end
    Tab("home", T("tab.home"), 1); Tab("scripts", T("tab.scripts"), 2)
    Tab("perf", T("tab.perf"), 3); Tab("cur", T("tab.cur"), 4); Tab("extras", T("tab.extras"), 5); Tab("settings", T("tab.settings"), 6)

    local content = mk("Frame", {
        Position = UDim2.fromOffset(16, 92), Size = UDim2.new(1, -32, 0, 296),
        BackgroundTransparency = 1, ClipsDescendants = true, Parent = card,
    })
    local pageHome     = mk("Frame", { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Parent = content })
    local pageScripts  = mk("Frame", { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Visible = false, Parent = content })
    local pageCur      = mk("Frame", { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Visible = false, Parent = content })
    local pagePerf     = Scroll(content, { Size = UDim2.fromScale(1, 1), Visible = false })
    local pageSettings = Scroll(content, { Size = UDim2.fromScale(1, 1), Visible = false })
    local pageExtras   = Scroll(content, { Size = UDim2.fromScale(1, 1), Visible = false })
    for _, sc in ipairs({ pagePerf, pageSettings, pageExtras }) do
        List(sc, 6)
        pad(sc, 0, 8, 0, 0)
    end
    local pages = { home = pageHome, scripts = pageScripts, perf = pagePerf, cur = pageCur, extras = pageExtras, settings = pageSettings }

    local function showTab(name)
        for key, page in pairs(pages) do page.Visible = (key == name) end
        for key, b in pairs(tabs) do
            local active = (key == name)
            tw(b, {
                BackgroundColor3 = active and P.Accent or P.Field,
                BackgroundTransparency = active and 0.05 or 1,
                TextColor3 = active and P.AccentText or P.Dim,
            })
        end
    end
    ctx.showTab = showTab
    for key, b in pairs(tabs) do
        b.MouseButton1Click:Connect(function() showTab(key) end)
    end

    -- Pie: estado actual y botón de ejecución
    local footer = mk("Frame", { Position = UDim2.fromOffset(16, 396), Size = UDim2.new(1, -32, 0, 40), BackgroundTransparency = 1, Parent = card })
    local banner = Card(footer, { Size = UDim2.new(1, -136, 1, 0) })
    local bannerDot = mk("Frame", {
        Position = UDim2.fromOffset(12, 16), Size = UDim2.fromOffset(8, 8),
        BackgroundColor3 = P.Dim, BorderSizePixel = 0, Parent = banner,
    })
    corner(bannerDot, 4)
    local bannerText = Lbl(banner, T("ui.ready"), 11, P.Dim, F.Med, {
        Position = UDim2.fromOffset(28, 0), Size = UDim2.new(1, -40, 1, 0),
        TextWrapped = true, TextYAlignment = Enum.TextYAlignment.Center,
    })
    local btnCancelRejoin = Btn(banner, T("ui.cancel"), "danger", {
        AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -8, 0.5, 0),
        Size = UDim2.fromOffset(76, 26), Visible = false,
    })
    local btnRun = Btn(footer, T("ui.run"), "primary", {
        AnchorPoint = Vector2.new(1, 0), Position = UDim2.fromScale(1, 0), Size = UDim2.fromOffset(128, 40),
    })

    -- Páginas
    local home = buildHome(pageHome, ctx)
    ctx.home = home
    local sp = buildScripts(pageScripts)
    local perfUI = buildPerf(pagePerf, ctx)
    local curUI = buildCurrency(pageCur, ctx)
    local settings = buildSettings(pageSettings, ctx)
    local extras = buildExtras(pageExtras, ctx)
    -- el autoclicker no hace clic encima de la ventana ni del botón flotante
    Click.uiRect = function()
        local t = {}
        if card.Visible then t[#t + 1] = card end
        if fab.Visible then t[#t + 1] = fab end
        return t
    end

    local function setBlurState() setBlur(card.Visible and cfg.blur and P.glassy) end
    ctx.updateBlur = setBlurState

    local function setHidden(h)
        card.Visible = not h
        fab.Visible = h
        setBlurState()
    end

    local function refreshAll()
        pcall(home.refresh)
        pcall(perfUI.refresh)
        pcall(curUI.refresh)
        pcall(paintMetrics)
        if home.statusColor then fabDot.BackgroundColor3 = home.statusColor end
        pcall(settings.refreshLog)
        pcall(extras.refresh)
    end

    uiHook = function(kind, msg)
        local col = ({ ok = P.Good, warn = P.Warn, error = P.Bad, info = P.Dim })[kind] or P.Dim
        bannerDot.BackgroundColor3 = col
        bannerText.Text = msg
        bannerText.TextColor3 = (kind == "info") and P.Dim or col
        refreshAll()
    end

    cdHook = function(visible, text)
        btnCancelRejoin.Visible = visible
        bannerText.Size = UDim2.new(1, visible and -120 or -40, 1, 0)
        if visible and text then
            bannerDot.BackgroundColor3 = P.Warn
            bannerText.Text, bannerText.TextColor3 = text, P.Warn
        end
    end
    btnCancelRejoin.MouseButton1Click:Connect(function() rejoinCtl.cancel = true end)

    -- Minimizar automáticamente cuando los scripts terminan de cargar sin errores
    afterAutoRun = function()
        if cfg.autoMinimize and curGui == gui then
            setHidden(true)
            log("info", "u.minimized", cfg.uiKey)
        end
    end

    btnRun.MouseButton1Click:Connect(function() sp.run() end)
    btnHide.MouseButton1Click:Connect(function() setHidden(true) end)
    fab.MouseButton1Click:Connect(function() setHidden(false) end)
    btnClose.MouseButton1Click:Connect(closeUI)
    connect(UIS.InputBegan, function(i, gp)
        if not gp and i.KeyCode.Name == cfg.uiKey then setHidden(card.Visible) end
    end)

    -- Estado inicial
    sp.init()
    showTab(startTab or "home")
    setBlurState()
    refreshAll()

    -- Actualización periódica (FPS, ping, estado de scripts, teletransporte)
    task.spawn(function()
        while alive() and curGui == gui do
            task.wait(1)
            pcall(paintMetrics)
            if card.Visible or fab.Visible then
                pcall(home.refresh)
                pcall(perfUI.refresh)
                pcall(curUI.refresh)
                if home.statusColor then fabDot.BackgroundColor3 = home.statusColor end
            end
        end
    end)
end

return buildUI
end)()

---------------------------------------------------------------------
-- Resumen periódico por webhook (monedas ganadas y rendimiento de esta cuenta)
---------------------------------------------------------------------
task.spawn(function()
    task.wait(20 + math.random(0, 30)) -- desfase para que 20 cuentas no avisen a la vez
    local last = os.clock()
    while alive() do
        task.wait(30)
        local w = cfg.webhook
        if w.enabled and w.url ~= "" and (w.report or 0) > 0 and os.clock() - last >= w.report * 60 then
            last = os.clock()
            local lines = { T("wh.report", fmtTime(os.clock() - SESSION_T0), metrics.fps, metrics.ping, metrics.mem) }
            local ok, items = pcall(Cur.snapshot)
            if ok and type(items) == "table" then
                for _, it in ipairs(items) do
                    if it.value then
                        local line = tostring(it.displayName) .. ": " .. fmtNum(it.value)
                        if it.gain then
                            line = line .. string.format(" (%s%s, %s/h)", it.gain >= 0 and "+" or "", fmtNum(it.gain), fmtNum(it.rate or 0))
                        end
                        lines[#lines + 1] = line
                    end
                end
            end
            notify("report", table.concat(lines, "\n"))
        end
    end
end)

---------------------------------------------------------------------
-- Inicio
---------------------------------------------------------------------
buildUI("home")
fetchGameName()
tpEvent("session", tostring(game.PlaceId), (game.JobId ~= "" and game.JobId:sub(1, 6)) or "local")

-- Pregunta a Roblox a qué universo pertenece un lugar
local function placeToUniverse(pid)
    local urls = {
        "https://apis.roblox.com/universes/v1/places/" .. pid .. "/universe",
        "https://api.roblox.com/universes/get-universe-containing-place?placeid=" .. pid,
    }
    for _, url in ipairs(urls) do
        local body = fetch(url)
        if type(body) == "string" then
            local ok, data = pcall(function() return HttpService:JSONDecode(body) end)
            if ok and type(data) == "table" then
                local uid = tonumber(data.universeId or data.UniverseId)
                if uid then return tostring(math.floor(uid)) end
            end
        end
    end
end

-- Si el lugar coincide por ID, se recuerda su universo para detectar los demás lugares del juego
local function learnUniverse()
    local k, kind = currentGameKey()
    local uid = tostring(game.GameId)
    if k and kind == "place" and cfg.byUniverse and uid ~= "0" then
        local g = cfg.games[k]
        g.uni = g.uni or {}
        local has = false
        for _, x in ipairs(g.uni) do if x == uid then has = true end end
        if not has then
            table.insert(g.uni, uid)
            saveConfig()
            log("info", "u.learned", uid, g.name)
        end
    end
end

local function startAuto()
    learnUniverse()
    if cfg.autorun then
        local l = autoList()
        if #l > 0 then
            -- ventana de gracia: deja que el autoexec del executor termine de crear sus interfaces
            if LIM.WARMUP > 0 then task.wait(LIM.WARMUP) end
            if not alive() then return end
            log("info", "u.autorun", #l, tostring(game.PlaceId))
            runList(l, false, false, true)
        else
            log("info", "u.unlinked", tostring(game.PlaceId))
            if perfHook then perfHook() end
        end
    else
        log("info", "u.autorun_off")
        if perfHook then perfHook() end
    end
end

if currentGameKey() or not cfg.byUniverse or game.GameId == 0 then
    startAuto()
else
    -- Este lugar no está vinculado: se averigua el universo de cada perfil y se compara
    Perf.detecting = true
    log("info", "u.detecting")
    task.spawn(function()
        local changed = false
        for id, g in pairs(cfg.games) do
            if id ~= "*" and #(g.uni or {}) == 0 then
                local pids = { id }
                for _, x in ipairs(g.ids or {}) do pids[#pids + 1] = x end
                for _, pid in ipairs(pids) do
                    local uid = placeToUniverse(pid)
                    if uid then
                        g.uni = g.uni or {}
                        table.insert(g.uni, uid)
                        changed = true
                        break
                    end
                end
            end
        end
        if changed then saveConfig() end
        Perf.detecting = false
        local k = currentGameKey()
        if k then log("ok", "u.matched_uni", cfg.games[k].name) end
        startAuto()
    end)
end
