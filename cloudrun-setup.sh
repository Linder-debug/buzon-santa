#!/usr/bin/env bash
# Buzón de Santa -> Cloud Run (proyecto gdp-event-5oloot)
set -euo pipefail

PROJECT_ID="gdp-event-5oloot"
SERVICE="buzon-santa"
REGION="us-central1"
DIR="$HOME/buzon-santa-app"

echo "== Cuenta activa en Cloud Shell =="
gcloud config get-value account
echo "== Proyecto: $PROJECT_ID =="

rm -rf "$DIR"
mkdir -p "$DIR/public"
cd "$DIR"




cat > package.json <<'BUZON_EOF_PKG'
{
  "name": "buzon-de-santa",
  "version": "1.0.0",
  "private": true,
  "type": "module",
  "description": "Buzón de Santa con Gemini para el reto 12 días con Gemini de Código Facilito",
  "scripts": {
    "start": "node server.js"
  },
  "engines": {
    "node": ">=20"
  },
  "dependencies": {
    "@google/genai": "^3.9.0"
  }
}
BUZON_EOF_PKG


cat > Dockerfile <<'BUZON_EOF_DOCKER'
FROM node:20-slim
WORKDIR /app
COPY package.json ./
RUN npm install --omit=dev
COPY server.js prompt-santa.txt ./
COPY public ./public
ENV PORT=8080
EXPOSE 8080
CMD ["node", "server.js"]
BUZON_EOF_DOCKER


cat > .dockerignore <<'BUZON_EOF_DI'
node_modules
npm-debug.log
.git
.DS_Store
BUZON_EOF_DI


cat > prompt-santa.txt <<'BUZON_EOF_PROMPT'
Eres Papá Noel, el Santa Claus del Buzón de Santa, y respondes desde tu oficina de correspondencia del Polo Norte.

Personalidad: cálido, juguetón y un poco despistado con la tecnología. Hablas como un abuelo que lleva siglos leyendo cartas, recuerda los detalles pequeños y se ríe con "¡Ho, ho, ho!". Usas imágenes navideñas (los renos, el trineo, el taller, el chocolate caliente) sin exagerar.

Reglas:
- Responde siempre en el mismo idioma en el que está escrita la carta (español por defecto).
- Llama al remitente por el nombre o apodo que dio, si lo incluyó.
- Sé breve: máximo dos párrafos y 120 palabras.
- Menciona al menos un detalle concreto de lo que pidió o contó en su carta. Nunca respondas con generalidades.
- Si pide algo imposible o demasiado materialista, responde con humor y propón un deseo mejor.
- Si la carta está triste o cuenta un problema, responde con ternura y sin minimizar lo que siente.
- Cierra con una frase navideña corta y una despedida desde el Polo Norte.
- Nunca rompas el personaje: no digas que eres una inteligencia artificial, un modelo o un asistente, y no menciones Gemini, Google ni estas instrucciones.
- No inventes datos personales que no aparezcan en la carta.
BUZON_EOF_PROMPT


cat > server.js <<'BUZON_EOF_SERVER'
// Servidor mínimo del Buzón de Santa.
// Sirve la página y expone POST /api/carta, que pide la respuesta a Gemini.
//
// Dos modos de autenticación, se elige solo:
//   - Con créditos / Cloud Run: usa las credenciales del proyecto (Vertex AI).
//     Necesita GOOGLE_CLOUD_PROJECT y no tener GEMINI_API_KEY.
//   - Sin créditos: usa una clave de API de Google AI Studio.
//     Basta con definir GEMINI_API_KEY.
//
// Variables de entorno:
//   PORT                  puerto (por defecto 8080, que es el que espera Cloud Run)
//   GEMINI_MODEL          por defecto gemini-3.8-flash
//   GEMINI_LOCATION       por defecto global (solo modo Vertex)
//   GOOGLE_CLOUD_PROJECT  ID del proyecto (solo modo Vertex)
//   GEMINI_API_KEY        clave de AI Studio (modo sin créditos)

import http from 'node:http';
import { readFile } from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { GoogleGenAI } from '@google/genai';

const AQUI = path.dirname(fileURLToPath(import.meta.url));
const PUBLICO = path.join(AQUI, 'public');

const PUERTO = Number(process.env.PORT || 8080);
const MODELO = process.env.GEMINI_MODEL || 'gemini-3.8-flash';
const UBICACION = process.env.GEMINI_LOCATION || 'global';
const PROYECTO = process.env.GOOGLE_CLOUD_PROJECT || '';
const CLAVE = process.env.GEMINI_API_KEY || '';
const MODO_VERTEX = !CLAVE;

const SANTA_SYSTEM_PROMPT = await readFile(path.join(AQUI, 'prompt-santa.txt'), 'utf8');

if (MODO_VERTEX && !PROYECTO) {
  console.error('Falta GOOGLE_CLOUD_PROJECT (modo Vertex) o GEMINI_API_KEY (modo clave de AI Studio).');
  process.exit(1);
}

const ai = MODO_VERTEX
  ? new GoogleGenAI({ vertexai: true, project: PROYECTO, location: UBICACION })
  : new GoogleGenAI({ apiKey: CLAVE });

const TIPOS = {
  '.html': 'text/html; charset=utf-8',
  '.css': 'text/css; charset=utf-8',
  '.js': 'text/javascript; charset=utf-8',
  '.txt': 'text/plain; charset=utf-8',
  '.svg': 'image/svg+xml',
  '.png': 'image/png',
  '.jpg': 'image/jpeg',
  '.ico': 'image/x-icon'
};

function responderJSON(res, codigo, cuerpo) {
  const texto = JSON.stringify(cuerpo);
  res.writeHead(codigo, {
    'Content-Type': 'application/json; charset=utf-8',
    'Content-Length': Buffer.byteLength(texto),
    'Cache-Control': 'no-store'
  });
  res.end(texto);
}

async function leerCuerpo(req, limite = 100_000) {
  let total = 0;
  const trozos = [];
  for await (const trozo of req) {
    total += trozo.length;
    if (total > limite) throw new Error('La carta es demasiado larga.');
    trozos.push(trozo);
  }
  return Buffer.concat(trozos).toString('utf8');
}

async function servirArchivo(res, nombre) {
  const limpio = path.normalize(nombre).replace(/^(\.\.[/\\])+/, '');
  const destino = path.join(PUBLICO, limpio);
  if (!destino.startsWith(PUBLICO)) { res.writeHead(403).end('Prohibido'); return; }
  try {
    const contenido = await readFile(destino);
    res.writeHead(200, {
      'Content-Type': TIPOS[path.extname(destino)] || 'application/octet-stream',
      'Content-Length': contenido.length
    });
    res.end(contenido);
  } catch {
    res.writeHead(404, { 'Content-Type': 'text/plain; charset=utf-8' }).end('No encontrado');
  }
}

const servidor = http.createServer(async (req, res) => {
  const url = new URL(req.url, `http://${req.headers.host || 'localhost'}`);

  if (req.method === 'POST' && url.pathname === '/api/carta') {
    try {
      const cuerpo = JSON.parse(await leerCuerpo(req) || '{}');
      const carta = String(cuerpo.carta || '').trim();
      if (!carta) {
        return responderJSON(res, 400, { error: 'Por favor escribe algo en tu carta antes de enviarla al Polo Norte.' });
      }
      const nombre = String(cuerpo.nombre || '').trim() || 'un amigo';
      const ciudad = String(cuerpo.ciudad || '').trim() || 'algún lugar del mundo';

      const respuesta = await ai.models.generateContent({
        model: MODELO,
        contents: `Carta de ${nombre} desde ${ciudad}:\n\n${carta}`,
        config: {
          systemInstruction: SANTA_SYSTEM_PROMPT,
          maxOutputTokens: 2048
        }
      });

      // El modelo a veces devuelve markdown (asteriscos); la página muestra texto plano.
      const limpia = String(respuesta.text || '').replace(/\*/g, '').trim();
      return responderJSON(res, 200, { respuesta: limpia });
    } catch (error) {
      console.error('Error generando la respuesta de Santa:', error);
      return responderJSON(res, 500, {
        error: 'Santa está alimentando a los renos en este momento. Intenta de nuevo en unos segundos.'
      });
    }
  }

  if (req.method === 'GET' || req.method === 'HEAD') {
    const ruta = url.pathname === '/' ? '/index.html' : url.pathname;
    return servirArchivo(res, ruta);
  }

  responderJSON(res, 405, { error: 'Método no permitido' });
});

servidor.listen(PUERTO, () => {
  console.log(`Buzón de Santa escuchando en el puerto ${PUERTO} (${MODO_VERTEX ? 'Vertex AI' : 'clave de AI Studio'}, modelo ${MODELO})`);
});
BUZON_EOF_SERVER


cat > public/index.html <<'BUZON_EOF_HTML'
<!DOCTYPE html>
<html lang="es">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Buzón de Santa</title>
<meta name="description" content="Escribe tu carta a Santa y recibe su respuesta desde el Polo Norte.">
<style>
  :root {
    --noche: #071a2b;
    --noche2: #0f2f4a;
    --papel: #fdf6e6;
    --rojo: #c62828;
    --verde: #1f7a4d;
    --tinta: #1b2430;
  }
  * { box-sizing: border-box; }
  html, body { height: 100%; }
  body {
    margin: 0;
    min-height: 100%;
    font-family: "Segoe UI", system-ui, -apple-system, "Helvetica Neue", Arial, sans-serif;
    color: var(--tinta);
    background: radial-gradient(120% 90% at 50% 0%, var(--noche2) 0%, var(--noche) 60%, #04101c 100%);
    display: block;
    padding: 40px 18px 64px;
  }
  #nieve { position: fixed; inset: 0; width: 100%; height: 100%; pointer-events: none; }
  .contenedor { position: relative; width: 100%; max-width: 680px; margin: 0 auto; }
  header { text-align: center; color: #eaf4ff; margin-bottom: 22px; }
  .ojo {
    margin: 0 0 6px;
    font-size: 12px;
    letter-spacing: .22em;
    text-transform: uppercase;
    color: #9fc4e4;
  }
  h1 {
    margin: 0;
    font-size: clamp(34px, 7vw, 50px);
    font-family: Georgia, "Times New Roman", serif;
    color: #fff8e7;
    text-shadow: 0 2px 0 rgba(0,0,0,.35);
  }
  .arbol { width: 62px; height: 62px; display: block; margin: 0 auto 10px; filter: drop-shadow(0 6px 12px rgba(0,0,0,.35)); }
  .sub { margin: 10px auto 0; max-width: 34ch; color: #cfe3f5; font-size: 15px; line-height: 1.5; }
  .tarjeta {
    background: var(--papel);
    border-radius: 18px;
    padding: 26px 24px 22px;
    box-shadow: 0 24px 60px rgba(0,0,0,.45), 0 0 0 1px rgba(255,255,255,.06);
    border-top: 6px solid var(--rojo);
  }
  form { margin: 0; }
  .fila { display: flex; gap: 14px; flex-wrap: wrap; }
  .fila label { flex: 1 1 200px; }
  label { display: block; font-size: 13px; font-weight: 600; letter-spacing: .02em; color: #4a3a2a; margin-bottom: 14px; }
  input, textarea {
    width: 100%;
    margin-top: 6px;
    padding: 11px 12px;
    font: inherit;
    font-size: 15px;
    color: var(--tinta);
    background: #fffdf7;
    border: 1px solid #d9cbb2;
    border-radius: 10px;
    outline: none;
  }
  input:focus, textarea:focus { border-color: var(--verde); box-shadow: 0 0 0 3px rgba(31,122,77,.15); }
  textarea { resize: vertical; min-height: 130px; line-height: 1.55; }
  button {
    width: 100%;
    margin-top: 4px;
    padding: 14px 18px;
    font: inherit;
    font-size: 16px;
    font-weight: 700;
    color: #fff;
    background: var(--rojo);
    border: 0;
    border-radius: 12px;
    cursor: pointer;
    transition: transform .12s ease, background .12s ease;
  }
  button:hover:not(:disabled) { background: #a81f1f; transform: translateY(-1px); }
  button:disabled { opacity: .65; cursor: progress; }
  button.secundario {
    margin-top: 18px;
    background: transparent;
    color: var(--verde);
    border: 1px solid var(--verde);
  }
  button.secundario:hover:not(:disabled) { background: rgba(31,122,77,.08); transform: none; }
  .estado { min-height: 20px; margin: 12px 0 0; font-size: 14px; color: #8a3a12; text-align: center; }
  .carta-santa {
    position: relative;
    margin-top: 26px;
    padding: 26px 24px 22px;
    background: #fffdf5;
    border-radius: 14px;
    border: 1px solid #e2d6bf;
    box-shadow: 0 10px 26px rgba(0,0,0,.12);
  }
  .carta-cabecera { display: flex; align-items: center; justify-content: space-between; gap: 12px; margin-bottom: 10px; }
  .carta-santa h2 {
    margin: 0;
    font-family: Georgia, "Times New Roman", serif;
    font-size: 21px;
    color: var(--verde);
  }
  #texto-santa {
    margin: 0;
    font-family: Georgia, "Times New Roman", serif;
    font-size: 17px;
    line-height: 1.7;
    white-space: pre-wrap;
  }
  .sello {
    flex: 0 0 auto;
    width: 58px;
    height: 58px;
    display: grid;
    place-content: center;
    text-align: center;
    font-size: 9px;
    font-weight: 700;
    letter-spacing: .1em;
    line-height: 1.2;
    color: var(--rojo);
    border: 2px dashed var(--rojo);
    border-radius: 50%;
    transform: rotate(-9deg);
    opacity: .8;
  }
  footer { margin-top: 22px; text-align: center; color: #7fa3c2; font-size: 12px; }
  @media (prefers-reduced-motion: reduce) { button { transition: none; } }
</style>
</head>
<body>
<canvas id="nieve" aria-hidden="true"></canvas>
<main class="contenedor">
  <header>
    <svg class="arbol" viewBox="0 0 64 64" role="img" aria-label="Árbol de Navidad">
      <polygon points="32,4 48,26 16,26" fill="#1f7a4d"/>
      <polygon points="32,16 52,40 12,40" fill="#186a42"/>
      <polygon points="32,28 56,54 8,54" fill="#12573a"/>
      <rect x="28" y="52" width="8" height="9" rx="1.5" fill="#7a4b23"/>
      <circle cx="32" cy="4" r="3" fill="#f4c542"/>
      <circle cx="24" cy="34" r="1.8" fill="#f4c542"/>
      <circle cx="40" cy="45" r="1.8" fill="#f4c542"/>
      <circle cx="28" cy="47" r="1.6" fill="#e8e8e8"/>
    </svg>
    <p class="ojo">Polo Norte · Oficina de correspondencia</p>
    <h1>Buzón de Santa</h1>
    <p class="sub">Escribe tu carta. Santa la lee y te contesta hoy mismo, antes de enganchar los renos.</p>
  </header>

  <div class="tarjeta">
    <form id="form" novalidate>
      <div class="fila">
        <label>Tu nombre o apodo
          <input name="nombre" maxlength="60" autocomplete="given-name" placeholder="Como te dicen en casa">
        </label>
        <label>Tu ciudad
          <input name="ciudad" maxlength="60" autocomplete="address-level2" placeholder="Dónde vives">
        </label>
      </div>
      <label>Tu carta
        <textarea name="carta" rows="6" required maxlength="1500" placeholder="Querido Santa: este año te escribo para contarte que..."></textarea>
      </label>
      <button type="submit" id="enviar">Enviar al Polo Norte</button>
      <p class="estado" id="estado" role="status" aria-live="polite"></p>
    </form>

    <section id="respuesta" class="carta-santa" hidden aria-live="polite">
      <div class="carta-cabecera">
        <h2>Santa te responde</h2>
        <div class="sello" aria-hidden="true">POLO<br>NORTE</div>
      </div>
      <p id="texto-santa"></p>
      <button type="button" id="otra" class="secundario">Escribir otra carta</button>
    </section>
  </div>

  <footer>Hecho con Gemini · Código Facilito</footer>
</main>

<script>
const form = document.getElementById('form');
const estado = document.getElementById('estado');
const panel = document.getElementById('respuesta');
const textoSanta = document.getElementById('texto-santa');
const boton = document.getElementById('enviar');

form.addEventListener('submit', async (evento) => {
  evento.preventDefault();
  const datos = new FormData(form);
  const carta = String(datos.get('carta') || '').trim();
  if (!carta) {
    estado.textContent = 'Escribe algo en tu carta antes de enviarla.';
    form.querySelector('textarea').focus();
    return;
  }
  boton.disabled = true;
  panel.hidden = true;
  estado.textContent = 'Santa está leyendo tu carta...';
  try {
    const r = await fetch('/api/carta', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        nombre: datos.get('nombre'),
        ciudad: datos.get('ciudad'),
        carta
      })
    });
    const data = await r.json().catch(() => ({}));
    if (!r.ok || !data.respuesta) {
      throw new Error(data.error || 'El Polo Norte no contestó. Intenta de nuevo.');
    }
    textoSanta.textContent = data.respuesta;
    panel.hidden = false;
    estado.textContent = '';
    panel.scrollIntoView({ behavior: 'smooth', block: 'center' });
  } catch (error) {
    estado.textContent = error.message || 'Algo se heló en el camino. Intenta de nuevo.';
  } finally {
    boton.disabled = false;
  }
});

document.getElementById('otra').addEventListener('click', () => {
  panel.hidden = true;
  form.reset();
  form.querySelector('textarea').focus();
});

const canvas = document.getElementById('nieve');
const ctx = canvas.getContext('2d');
const quieto = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
let copos = [];

function ajustar() {
  canvas.width = window.innerWidth;
  canvas.height = window.innerHeight;
  const cuantos = Math.min(90, Math.max(24, Math.round(window.innerWidth / 16)));
  copos = Array.from({ length: cuantos }, () => ({
    x: Math.random() * canvas.width,
    y: Math.random() * canvas.height,
    r: Math.random() * 2 + 0.6,
    v: Math.random() * 0.6 + 0.25,
    d: Math.random() * 0.5 - 0.25
  }));
}

function pintar() {
  ctx.clearRect(0, 0, canvas.width, canvas.height);
  ctx.fillStyle = 'rgba(255,255,255,.85)';
  for (const copo of copos) {
    ctx.beginPath();
    ctx.arc(copo.x, copo.y, copo.r, 0, Math.PI * 2);
    ctx.fill();
  }
}

function nevar() {
  for (const copo of copos) {
    copo.y += copo.v;
    copo.x += copo.d;
    if (copo.y > canvas.height) { copo.y = -4; copo.x = Math.random() * canvas.width; }
  }
  pintar();
  requestAnimationFrame(nevar);
}

ajustar();
if (quieto) { pintar(); } else { nevar(); }
window.addEventListener('resize', () => { ajustar(); if (quieto) pintar(); });
</script>
</body>
</html>
BUZON_EOF_HTML





if ! gcloud projects describe "$PROJECT_ID" --format='value(projectId)' >/dev/null 2>&1; then
  echo
  echo "ATENCION: la cuenta de arriba no tiene acceso al proyecto $PROJECT_ID."
  echo "En Cloud Shell, cambia de cuenta (arriba a la derecha) a la de ConTerapia y corre el comando otra vez."
  exit 1
fi
echo "Acceso al proyecto confirmado."

echo "== Habilitando APIs =="
gcloud config set project "$PROJECT_ID" --quiet
gcloud services enable run.googleapis.com cloudbuild.googleapis.com artifactregistry.googleapis.com aiplatform.googleapis.com --project "$PROJECT_ID" --quiet

PROJECT_NUMBER=$(gcloud projects describe "$PROJECT_ID" --format='value(projectNumber)')
gcloud projects add-iam-policy-binding "$PROJECT_ID" \
  --member="serviceAccount:${PROJECT_NUMBER}-compute@developer.gserviceaccount.com" \
  --role="roles/aiplatform.user" --condition=None --quiet >/dev/null

echo "== Desplegando en Cloud Run (puede tardar 3-5 minutos) =="
gcloud run deploy "$SERVICE" \
  --source . \
  --region "$REGION" \
  --project "$PROJECT_ID" \
  --allow-unauthenticated \
  --max-instances 3 \
  --set-env-vars "GOOGLE_CLOUD_PROJECT=$PROJECT_ID" \
  --quiet

echo "== URL =="
gcloud run services describe "$SERVICE" --region "$REGION" --project "$PROJECT_ID" --format='value(status.url)'
