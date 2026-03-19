# Imagen base oficial de Python
FROM python:3.9-slim

# Instalar dependencias del sistema (ffmpeg necesario para pydub)
RUN apt-get update && apt-get install -y --no-install-recommends \
    ffmpeg \
    curl \
    && rm -rf /var/lib/apt/lists/*

# Establecer directorio de trabajo
WORKDIR /app

# Copiar archivo de dependencias primero (para cachear)
COPY requirements.txt .

# Instalar dependencias de Python
RUN pip install --no-cache-dir -r requirements.txt

# Descargar el modelo pequeño de Vosk (español)
RUN curl -L -o modelo.zip https://alphacephei.com/vosk/models/vosk-model-small-es-0.42.zip && \
    unzip modelo.zip && \
    rm modelo.zip && \
    mv vosk-model-small-es-0.42 /app/modelo_vosk

# Copiar el código del bot
COPY bot.py .

# Puerto que usará Render (se puede cambiar con variable de entorno)
EXPOSE 10000

# Comando de inicio
CMD ["python", "bot.py"]