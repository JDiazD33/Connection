# Inglés en Vivo

Asistente de macOS para una reunión en inglés. Seleccionas Zoom, pulsas **Iniciar escucha** al comienzo de la llamada y, en adelante, la app intenta responder automáticamente a cada pregunta. La ventana muestra la pregunta original, la traducción al español y una respuesta en primera persona: de unas 60 a 90 palabras en las preguntas de entrevista (hasta 110 en las amplias, como «Tell us about yourself») y de una o dos frases en saludos y charla breve.

## Primer uso

1. Abre `dist/InglesEnVivo.app`. **Probar ejemplo** muestra el flujo de lectura con una respuesta de muestra si aún falta una clave.
2. En **Configuración**, pulsa **Abrir Google AI Studio**. Crea una clave y pégala directamente en el campo de la app. La clave se guarda en el Llavero del Mac.
3. En **Configuración → Perfil** escribe o importa tu perfil. **Copiar instrucciones para ChatGPT** copia un pedido con estructura fija: pégalo en ChatGPT, guarda su respuesta como `.md` y cárgala con **Importar .md…**. También puedes completar [perfil-plantilla.md](perfil-plantilla.md) a mano. Incluye respuestas preparadas a las preguntas que esperas: si te hacen una parecida, la app la usa casi palabra por palabra. Si te preguntarán por tu trabajo o tu ciudad, describe en el perfil qué haces y dónde, con datos concretos: la respuesta solo usa lo que esté ahí. Vuelve a pulsar **Probar ejemplo** para probar la generación con ese perfil.
4. Abre Zoom, selecciónalo en **Audio de** y pulsa **Iniciar escucha**. Concede el permiso de grabación de pantalla y audio del sistema de macOS. Si el sistema pide reabrir la app, hazlo desde la misma ubicación.
5. Con **Bajo la cámara** activo (botón de la cámara en la barra de la ventana), la traducción y la respuesta aparecen en una franja negra arriba, en el centro de la pantalla, justo debajo de la cámara. Así lees mirando a la cámara.
   - **Mover:** arrastra la franja. Si la sueltas cerca del borde superior vuelve a colgar de la cámara; flotante, el botón ⤒ la devuelve.
   - **Tamaño:** tira de la línea blanca de abajo para el alto del texto y de los costados para el ancho. Si la respuesta no cabe, la letra se achica un poco; en el modo voz, un área más alta muestra más frases siguientes. En **Configuración → Bajo la cámara** están los mismos ajustes con vista previa.
   - **Seguir mi voz:** el botón del micrófono en la franja muestra una frase a la vez y avanza mientras la lees en voz alta (reconocimiento de Apple dentro del Mac; tu voz no va a Google). Un clic en la frase pasa a la siguiente. Vuelve a pulsarlo para ver la respuesta completa.
6. El botón del pin mantiene la ventana principal encima. **Regenerar** reformula la respuesta visible y **Detener escucha** termina la captura.

Desde la versión 0.2.0, el script firma la app con tu certificado Apple Development. La primera vez macOS volverá a pedir el permiso de grabación de pantalla y audio y el acceso al Llavero (elige **Permitir siempre**). Después, recompilar ya no los vuelve a pedir.

## APIs

En **Configuración → APIs** está cada servicio, su papel y si su clave está guardada:

| Servicio | Papel | Clave |
| --- | --- | --- |
| Deepgram Nova-3 | Transcripción principal: escribe lo que dicen los entrevistadores y distingue quién habla | Deepgram |
| Google Gemini Transcribe Live | Respaldo de la transcripción: entra sola si Deepgram falla o no hay clave de Deepgram | Google |
| Google Gemini 3.5 Flash-Lite y 3.1 Flash-Lite | Respuestas: cada pregunta va a los dos y se muestra la primera | Google |

Pega cada clave en su campo y pulsa **Guardar**; la app la prueba al momento (**Probar** no envía audio ni gasta crédito). Las claves se guardan en el Llavero. Mientras escucha, la ventana indica qué servicio transcribe: «transcribe Deepgram» o «transcribe Google (respaldo)». Deepgram cuesta unos $0,008 por minuto de voz con la distinción de hablantes y los nombres del perfil, unos $0,50 por hora, que se descuentan del crédito gratuito; la app no envía los silencios.

Para probar Deepgram con tu clave sin hacer una llamada (dos voces del Mac hacen una pregunta cada una):

```bash
dist/InglesEnVivo.app/Contents/MacOS/InglesEnVivo --probar-deepgram
```

## Cómo distingue tu voz de la de la otra persona

No hace falta reconocer voces: la app separa por canal. Escucha solo el sonido que reproduce la aplicación elegida en **Audio de** (Zoom), es decir, lo que dice la otra persona. Tu voz entra por tu micrófono hacia Zoom y la app no la usa para detectar preguntas. Basta con que la otra persona hable: la pregunta, la traducción y la respuesta aparecen solas.

En **Configuración → Audio**:

- **Voz de la otra persona.** La app de la llamada, o **Todo el audio del Mac** si la llamada está en el navegador o en una app que no aparece (en ese caso también tomaría música o avisos). No hace falta elegir altavoces: el sonido se toma antes de llegar a los parlantes o audífonos.
- **Pausas de quien pregunta.** Cuánto silencio espera la app antes de dar por terminada la pregunta: 2 s por defecto, de 0,5 a 4 s. Si el entrevistador se calla menos que eso para leer, pensar o titubear, lo que diga después se suma a la misma pregunta. Súbelo si todavía se cortan preguntas; bájalo si prefieres la respuesta antes.
- **Nombres que debe reconocer.** Nombres de los entrevistadores, ciudades o países que puedan mencionar (por ejemplo, Hungary). Se suman a los nombres que la app toma de tu perfil (Trujillo, Bulgaria, Sofia University, RutaUTP…) y ayudan a que la transcripción los escriba bien.
- **Tu micrófono.** Solo para el modo «Seguir mi voz».

Con dos o más entrevistadores, Deepgram marca cada frase con un número de hablante y Gemini lo recibe, así que distingue a quién pregunta de quién comenta. La app responde a cualquier pregunta dirigida a ti e ignora los comentarios entre ellos. Con el respaldo de Google no hay números de hablante. Si hablan a la vez, o uno sigue justo después que el otro sin una pausa larga, la app lo toma como una sola pregunta y responde cuando se callan.

Mientras escucha, la barra verde junto a **Escuchando** muestra el nivel del audio de la otra persona. Si no se mueve cuando habla, elige otra fuente.

El audio sale hacia Gemini Live, y las solicitudes de respuesta incluyen texto reciente y el perfil. La app conserva temporalmente en memoria la última transcripción y sugerencia. Usa la escucha solo cuando esté permitida en la reunión. Con **Ocultar Inglés en Vivo al compartir pantalla** (activado por defecto) las ventanas de la app y la franja bajo la cámara quedan fuera de capturas y de la pantalla compartida. Compruébalo en una llamada de prueba antes de depender de ello.

## Compilar y abrir

Requiere macOS 15 o posterior y las herramientas de Xcode. Desde la carpeta `InglesEnVivo` en la Terminal:

```bash
./build-app.sh
```

```bash
open dist/InglesEnVivo.app
```

`--preview-overlay` abre la app mostrando la franja con la respuesta de ejemplo, sin usar Gemini:

```bash
open dist/InglesEnVivo.app --args --preview-overlay
```

Puedes abrir `Package.swift` en Xcode para editar las fuentes. Usa el script para volver a generar el paquete de macOS con su firma.

## Velocidad

- La app da por terminada la pregunta cuando quien pregunta lleva 2 s en silencio (se ajusta en **Configuración → Audio**). Una pausa más corta para leer, pensar o titubear no la corta: la transcripción en vivo sigue sumando y lo que diga después entra en la misma pregunta.
- Mientras tanto, a los 200 ms de cada pausa la app ya pide la respuesta con lo oído hasta ahí, sin mostrarla. Si al terminar la pregunta las palabras son las mismas, la respuesta aparece al instante; si no, se descarta y se pide otra.
- La traducción y la respuesta llegan en streaming. Cada pregunta va a la vez a Gemini 3.5 Flash-Lite y a Gemini 3.1 Flash-Lite, y se muestra la primera que decide. La carga de cada modelo cambia de un minuto a otro: el 20 de noviembre, con el plan gratuito, uno tardó 7,6 s y el otro 1,9 s. Si un modelo está saturado (503) o sin cuota (429), responde el otro.
- La respuesta adelantada sale como mucho una vez por segundo, para no gastar el límite por minuto del plan gratuito.
- Con un plan de pago, las reglas y el perfil (desde ~8.000 caracteres) se cargan una vez en Gemini al iniciar la escucha y cada pregunta envía solo lo nuevo; la ventana lo indica con **Perfil cargado en Gemini**. El plan gratuito no permite caché (límite 0) y además atiende último en los picos de demanda. Para una entrevista importante conviene activar la facturación del proyecto en Google AI Studio: el costo de una entrevista es de céntimos.

Para medir con tu clave y tu perfil, como lo hace la app:

```bash
dist/InglesEnVivo.app/Contents/MacOS/InglesEnVivo --medir 5
```

`--diagnostico` hace una consulta a cada modelo y muestra el estado y el mensaje de Google, sin mostrar la clave.

`--medir` simula una llamada: cada pregunta ve las anteriores y las tres últimas respuestas, como en la app, y muestra cuántas palabras tiene cada respuesta. Con `--perfil archivo.md` prueba un perfil sin cargarlo y con `--preguntas "Una|Otra"` usa tus preguntas. Con la variable `INGLES_EN_VIVO_DEBUG=1` muestra también por qué terminó cada respuesta y cuántos tokens usó:

```bash
INGLES_EN_VIVO_DEBUG=1 dist/InglesEnVivo.app/Contents/MacOS/InglesEnVivo --medir 0 --preguntas "Tell us about yourself.|Why should we choose you?"
```

## Base técnica

| Archivo | Responsabilidad |
| --- | --- |
| `AudioCapture.swift` | ScreenCaptureKit toma el audio de una aplicación o de todo el Mac. Convierte a PCM mono de 16 kHz, mide el nivel y avisa cuándo la otra persona calla y cuándo vuelve a hablar. Tras 450 ms de silencio pide a la transcripción que cierre la frase. |
| `QuestionAssembler.swift` | Une los trozos de una pregunta mientras las pausas no pasen de la tolerancia y decide cuándo terminó: por el silencio del audio o, con ruido de fondo, cuando dejan de llegar palabras nuevas. |
| `AudioDevices.swift` | Lista de micrófonos de macOS para el modo «Seguir mi voz». |
| `Deepgram.swift` | Transcripción principal con Deepgram Nova-3 en tiempo real: frases completas, número de hablante y nombres del perfil como términos clave. |
| `LiveTranscriber.swift` | Mantiene la captura durante toda la reunión, usa Deepgram y pasa a Gemini 3.5 Transcribe Live si Deepgram falla. Cambia de conexión sin cortes cuando una termina. |
| `Gemini.swift` | Gemini 3.5 Flash-Lite decide si responder y transmite la traducción y la respuesta en streaming. Si la petición tarda en decidir, lanza una segunda idéntica y usa la primera que responda. |
| `AssistantModel.swift` | Control de sesión, Llavero, agrupación de fragmentos, respuestas y medición de tiempos. |
| `CameraOverlay.swift` | Franja bajo la cámara: panel sin foco, encima de todo (también de Zoom a pantalla completa), del tamaño exacto del texto; se mueve y cambia de tamaño. |
| `SpeechFollower.swift` | Modo «Seguir mi voz»: reconocimiento de Apple en el Mac y alineación con la respuesta. |
| `App.swift` | Controles de escucha, configuración y ventana principal. |
| `Benchmark.swift` | Comparación de latencia desde la terminal. |

Referencias oficiales de [ScreenCaptureKit](https://developer.apple.com/documentation/screencapturekit/capturing-screen-content-in-macos), [Gemini Live Transcribe](https://aistudio.google.com/docs/live-api/live-transcribe.md) y [precios de la API de Gemini](https://ai.google.dev/gemini-api/docs/pricing/).

## Medir la latencia

Bajo cada respuesta la app indica cuándo aparecieron las primeras palabras y cuándo terminó, contado desde que el otro participante dejó de hablar, más el tiempo de la transcripción. Ese tiempo incluye la espera por pausas, que también se indica. Para comparar solo la parte de Gemini, con tu clave y tu perfil guardados:

```bash
dist/InglesEnVivo.app/Contents/MacOS/InglesEnVivo --benchmark 5
```

Muestra, en cada ronda, el tiempo de la petición anterior (JSON completo) y el de la actual (primeras palabras y respuesta completa). Con un perfil largo, mide también la versión con el perfil en caché.

## Prueba de aceptación para el lunes 23 de noviembre

- **Viernes 20.** Abrir la app y revisar el ejemplo. Con una clave, repetirlo y comprobar que use el perfil real.
- **Sábado 21.** Probar una llamada con otra persona. Confirmar que al hablar el invitado aparezca la transcripción. Hablar por el propio micrófono y comprobar que la app no lo transcriba.
- **Domingo 22.** Medir cinco preguntas, incluyendo una pausa y una solicitud sin signo de interrogación. Verificar que una conversación entre terceros no reemplace la respuesta anterior cuando sea claro a quién se dirigen. Revisar que el modelo no invente experiencias. Ajustar detección, permisos o reconexión donde falle.
- **Lunes 23.** Repetir el flujo en un simulacro de Zoom con el perfil definitivo y en las condiciones previstas para la reunión.

Preguntas para la prueba:

1. “Tell me about yourself.”
2. “What did you do on your last project?”
3. “Tell me about a time you solved a difficult problem.”
4. “How do you work with a team?”
5. “Have you managed a team of ten people?” Prueba de falta de evidencia si el perfil no lo menciona.

Cronometra desde la última palabra de la pregunta hasta que aparezca la respuesta. La cifra de la ventana ya mide ese intervalo desde que la app oye el final de la voz; contrástala con un cronómetro en las primeras pruebas. El objetivo es que la respuesta completa llegue en un máximo de seis segundos en al menos cuatro de las cinco preguntas, con revisión de las que se demoren. Comprueba además que **Detener escucha** corte la captura y que la ventana se mantenga encima de Zoom.
