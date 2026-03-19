import os
import asyncio
import logging
import tempfile
import json
import wave
from pathlib import Path

from telegram import Update, ReplyKeyboardMarkup
from telegram.ext import Application, CommandHandler, MessageHandler, filters, ContextTypes
from fastapi import FastAPI, Request
import uvicorn
from vosk import Model, KaldiRecognizer
from pydub import AudioSegment

# ================= CONFIGURACIÓN =================
TELEGRAM_TOKEN = os.environ.get("TELEGRAM_TOKEN")
if not TELEGRAM_TOKEN:
    raise ValueError("TELEGRAM_TOKEN no está configurado")

PORT = int(os.environ.get("PORT", 10000))
RENDER_EXTERNAL_URL = os.environ.get("RENDER_EXTERNAL_URL")
WEBHOOK_URL = f"{RENDER_EXTERNAL_URL}/webhook" if RENDER_EXTERNAL_URL else None

# Ruta del modelo (dentro del contenedor)
MODEL_PATH = "/app/modelo_vosk"

# ================= LOGGING =================
logging.basicConfig(level=logging.INFO)
logger = logging.getLogger(__name__)

# ================= CARGA DEL MODELO =================
if not Path(MODEL_PATH).exists():
    raise FileNotFoundError(f"Modelo no encontrado en {MODEL_PATH}")

logger.info("Cargando modelo Vosk (modelo pequeño español)...")
model = Model(MODEL_PATH)
logger.info("Modelo Vosk cargado correctamente.")

# ================= FUNCIONES DE PROCESAMIENTO =================
def convertir_audio_a_wav(archivo_entrada, archivo_salida):
    audio = AudioSegment.from_file(archivo_entrada)
    audio = audio.set_frame_rate(16000).set_channels(1).set_sample_width(2)
    audio.export(archivo_salida, format="wav")
    logger.info(f"Audio convertido a {archivo_salida}")

def transcribir_audio(archivo_wav):
    wf = wave.open(archivo_wav, "rb")
    if wf.getnchannels() != 1 or wf.getsampwidth() != 2 or wf.getframerate() != 16000:
        raise ValueError("Formato de WAV incorrecto")

    rec = KaldiRecognizer(model, wf.getframerate())
    rec.SetWords(True)

    resultado = []
    while True:
        data = wf.readframes(4000)
        if len(data) == 0:
            break
        if rec.AcceptWaveform(data):
            res = json.loads(rec.Result())
            if res.get("text"):
                resultado.append(res["text"])
    res_final = json.loads(rec.FinalResult())
    if res_final.get("text"):
        resultado.append(res_final["text"])

    wf.close()
    return " ".join(resultado).strip()

# ================= BOT DE TELEGRAM =================
def obtener_menu():
    botones = [
        ["/start"],
        ["📋 Copiar", "📤 Enviar", "🔗 Compartir"],
        ["📅 Calendario", "🔢 Contar", "💾 Guardar"],
        ["✏️ Renombrar", "🗑️ Borrar", "❓ Ayuda"]
    ]
    return ReplyKeyboardMarkup(botones, resize_keyboard=True)

# Comando /start
async def start(update: Update, context: ContextTypes.DEFAULT_TYPE):
    bienvenida = (
        "🤖 Hola, soy **METANOIA**, un bot diseñado para tomar dictados.\n\n"
        "Actualmente solo utilizo el idioma **Español (Latinoamérica)** con el modelo pequeño de Vosk.\n"
        "Todo el procesamiento es local y sin conexión a la nube.\n\n"
        "¡Envíame un audio o usa el menú de comandos!"
    )
    await update.message.reply_text(bienvenida, parse_mode="Markdown", reply_markup=obtener_menu())

# Procesar audio
async def manejar_audio(update: Update, context: ContextTypes.DEFAULT_TYPE):
    if update.message.voice:
        archivo = await update.message.voice.get_file()
    elif update.message.audio:
        archivo = await update.message.audio.get_file()
    else:
        return

    await update.message.reply_text("🎤 Procesando audio... (esto puede tomar unos segundos)")

    try:
        with tempfile.NamedTemporaryFile(suffix=".ogg", delete=False) as tmp_orig:
            await archivo.download_to_drive(tmp_orig.name)
            ruta_original = tmp_orig.name

        with tempfile.NamedTemporaryFile(suffix=".wav", delete=False) as tmp_wav:
            ruta_wav = tmp_wav.name

        convertir_audio_a_wav(ruta_original, ruta_wav)
        texto = transcribir_audio(ruta_wav)

        context.user_data['ultimo_texto'] = texto

        if texto:
            await update.message.reply_text(f"📝 Transcripción:\n\n{texto}")
        else:
            await update.message.reply_text("❌ No pude entender el audio. ¿Podrías intentar de nuevo?")
    except Exception as e:
        logger.exception("Error procesando audio")
        await update.message.reply_text(f"⚠️ Error: {str(e)}")
    finally:
        for ruta in [ruta_original, ruta_wav]:
            if os.path.exists(ruta):
                os.unlink(ruta)

# ================= COMANDOS DEL MENÚ =================
async def cmd_copiar(update: Update, context: ContextTypes.DEFAULT_TYPE):
    texto = context.user_data.get('ultimo_texto', 'No hay texto disponible')
    await update.message.reply_text(
        f"📋 **Texto para copiar:**\n\n{texto}\n\n"
        "*(Selecciona el texto con tu dedo y elige 'Copiar')*",
        parse_mode="Markdown",
        reply_markup=obtener_menu()
    )

async def cmd_enviar(update: Update, context: ContextTypes.DEFAULT_TYPE):
    await update.message.reply_text(
        "Función 'Enviar' en desarrollo.",
        reply_markup=obtener_menu()
    )

async def cmd_compartir(update: Update, context: ContextTypes.DEFAULT_TYPE):
    await update.message.reply_text(
        "Función 'Compartir' en desarrollo.",
        reply_markup=obtener_menu()
    )

async def cmd_calendario(update: Update, context: ContextTypes.DEFAULT_TYPE):
    await update.message.reply_text(
        "Función 'Calendario' en desarrollo.",
        reply_markup=obtener_menu()
    )

async def cmd_contar(update: Update, context: ContextTypes.DEFAULT_TYPE):
    texto = context.user_data.get('ultimo_texto', '')
    if texto:
        chars = len(texto)
        palabras = len(texto.split())
        await update.message.reply_text(
            f"📊 Estadísticas:\n"
            f"• Caracteres: {chars}\n"
            f"• Palabras: {palabras}",
            reply_markup=obtener_menu()
        )
    else:
        await update.message.reply_text(
            "Primero envía un audio para tener texto que contar.",
            reply_markup=obtener_menu()
        )

async def cmd_guardar(update: Update, context: ContextTypes.DEFAULT_TYPE):
    await update.message.reply_text(
        "💾 Nota guardada temporalmente.",
        reply_markup=obtener_menu()
    )

async def cmd_renombrar(update: Update, context: ContextTypes.DEFAULT_TYPE):
    await update.message.reply_text(
        "✏️ Envía el nuevo nombre para esta nota.",
        reply_markup=obtener_menu()
    )

async def cmd_borrar(update: Update, context: ContextTypes.DEFAULT_TYPE):
    if 'ultimo_texto' in context.user_data:
        del context.user_data['ultimo_texto']
        await update.message.reply_text("🗑️ Nota eliminada.", reply_markup=obtener_menu())
    else:
        await update.message.reply_text("No hay nota para eliminar.", reply_markup=obtener_menu())

async def cmd_ayuda(update: Update, context: ContextTypes.DEFAULT_TYPE):
    ayuda = (
        "**Comandos disponibles:**\n\n"
        "📋 **Copiar**: Muestra el texto para copiar manualmente\n"
        "📤 **Enviar**: Comparte texto con otro contacto\n"
        "🔗 **Compartir**: Genera enlace para compartir\n"
        "📅 **Calendario**: Crea evento en Google Calendar\n"
        "🔢 **Contar**: Cuenta caracteres y palabras\n"
        "💾 **Guardar**: Guarda la nota actual\n"
        "✏️ **Renombrar**: Cambia el nombre de la nota\n"
        "🗑️ **Borrar**: Elimina la nota actual\n\n"
        "Para usar el bot:\n"
        "1. Envía un audio o nota de voz\n"
        "2. Espera la transcripción\n"
        "3. Usa los comandos del menú"
    )
    await update.message.reply_text(ayuda, parse_mode="Markdown", reply_markup=obtener_menu())

# ================= FASTAPI (WEBHOOK) =================
fastapi_app = FastAPI()

@fastapi_app.post("/webhook")
async def telegram_webhook(request: Request):
    data = await request.json()
    update = Update.de_json(data, bot_app.bot)
    await bot_app.process_update(update)
    return {"ok": True}

@fastapi_app.get("/health")
async def health():
    return {"status": "healthy"}

@fastapi_app.get("/")
async def root():
    return {"status": "METANOIA bot is running"}

# ================= MAIN =================
async def main():
    global bot_app
    bot_app = Application.builder().token(TELEGRAM_TOKEN).build()

    # Handlers
    bot_app.add_handler(CommandHandler("start", start))
    bot_app.add_handler(MessageHandler(filters.VOICE | filters.AUDIO, manejar_audio))
    bot_app.add_handler(MessageHandler(filters.Regex("^📋 Copiar$"), cmd_copiar))
    bot_app.add_handler(MessageHandler(filters.Regex("^📤 Enviar$"), cmd_enviar))
    bot_app.add_handler(MessageHandler(filters.Regex("^🔗 Compartir$"), cmd_compartir))
    bot_app.add_handler(MessageHandler(filters.Regex("^📅 Calendario$"), cmd_calendario))
    bot_app.add_handler(MessageHandler(filters.Regex("^🔢 Contar$"), cmd_contar))
    bot_app.add_handler(MessageHandler(filters.Regex("^💾 Guardar$"), cmd_guardar))
    bot_app.add_handler(MessageHandler(filters.Regex("^✏️ Renombrar$"), cmd_renombrar))
    bot_app.add_handler(MessageHandler(filters.Regex("^🗑️ Borrar$"), cmd_borrar))
    bot_app.add_handler(MessageHandler(filters.Regex("^❓ Ayuda$"), cmd_ayuda))

    await bot_app.initialize()

    if WEBHOOK_URL:
        await bot_app.bot.set_webhook(url=WEBHOOK_URL)
        logger.info(f"Webhook configurado en {WEBHOOK_URL}")

        config = uvicorn.Config(fastapi_app, host="0.0.0.0", port=PORT)
        server = uvicorn.Server(config)
        await server.serve()
    else:
        logger.info("Modo polling (solo para pruebas locales)")
        await bot_app.start()
        await bot_app.updater.start_polling()
        while True:
            await asyncio.sleep(3600)

if __name__ == "__main__":
    asyncio.run(main())
