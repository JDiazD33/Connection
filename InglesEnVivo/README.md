# Connection

Connection escucha las preguntas en inglés de una reunión de macOS y muestra una respuesta en primera persona y la traducción de la pregunta. Usa la memoria del perfil para las respuestas preparadas. Para las demás, pide una o dos frases en la charla breve, unas 35 a 60 palabras en una entrevista y hasta 85 para preguntas de varias partes.

## Primer uso

1. Abre `dist/Connection.app`. **Probar ejemplo** muestra el flujo de lectura con una respuesta de muestra si aún falta una clave.
2. En **Configuración**, pulsa **Abrir Google AI Studio**. Crea una clave y pégala directamente en el campo de la app. La clave se guarda en el Llavero del Mac.
3. En **Configuración → Perfil**, escribe los apuntes de la ocasión, por ejemplo «Beca de ingeniería en Hungría» o «Entrevista de desarrollo de software en Chile». Pulsa **Copiar instrucciones para ChatGPT**. Pega el texto en ChatGPT, revisa los datos, guarda la respuesta como `perfil.md` y usa **Importar .md…**. También puedes completar [perfil-plantilla.md](perfil-plantilla.md) a mano.
4. Abre Zoom, selecciónalo en **Audio de** y pulsa **Iniciar escucha**. Concede el permiso de grabación de pantalla y audio del sistema de macOS. Si el sistema pide reabrir la app, hazlo desde la misma ubicación.
5. Con **Bajo la cámara** activo (botón de la cámara en la barra de la ventana), la traducción y la respuesta aparecen en una franja negra arriba, en el centro de la pantalla, justo debajo de la cámara. Así lees mirando a la cámara.
   - **Mover:** arrastra la franja. Si la sueltas cerca del borde superior vuelve a colgar de la cámara; flotante, el botón ⤒ la devuelve.
   - **Tamaño:** tira de la línea blanca de abajo para el alto del texto y de los costados para el ancho. Si la respuesta no cabe, la letra se achica un poco; en el modo voz, un área más alta muestra más frases siguientes. En **Configuración → Bajo la cámara** están los mismos ajustes con vista previa.
   - **Seguir mi voz:** el botón del micrófono en la franja muestra una frase a la vez y avanza mientras la lees en voz alta (reconocimiento de Apple dentro del Mac; tu voz no va a Google). Un clic en la frase pasa a la siguiente. Vuelve a pulsarlo para ver la respuesta completa.
6. El botón del pin mantiene la ventana principal encima. **Regenerar** reformula la respuesta visible y **Detener escucha** termina la captura.

## Qué muestran los controles

- **Franja** (cámara) muestra u oculta el texto bajo la cámara. En reposo puedes desactivarla y volver a activarla para ver una muestra local. La cámara no se enciende.
- **Fijar** (pin) mantiene la ventana principal sobre las demás ventanas. Cuando dice **Fijada**, pulsa otra vez para soltarla. La franja se controla por separado.
- **Configuración** (engranaje) permite ajustar la escucha y la lectura, las claves y el perfil antes de la llamada.

En **Configuración → Pregunta** elige **Siempre**, **Por tiempo** u **Oculta** de manera independiente para la ventana principal y para la franja bajo la cámara. El ajuste afecta tanto al original en inglés como a la traducción. Al ocultarlos, la respuesta sube suavemente. Se respeta «Reducir movimiento» de macOS.

En **Por tiempo**, la cuenta comienza al aparecer las primeras palabras de la respuesta. Dura 10 segundos de forma predeterminada, ajustable de 5 a 60 en pasos de 5. Cada respuesta nueva reinicia el tiempo. Puedes regenerar la respuesta aunque la pregunta ya se haya ocultado.

La app mantiene el identificador de la versión anterior para conservar las preferencias y las referencias del Llavero. Si tienes abierta esa versión, ciérrala antes de abrir `dist/Connection.app`.

## Memoria y apuntes de entrevista

Connection prepara un índice al abrir la aplicación y cuando cambias el Markdown, los apuntes o el vocabulario. La pestaña **Perfil** indica cuántas respuestas están disponibles y cuántos apuntes leyó. Los apuntes de entrevista se guardan en este Mac y tienen prioridad. Si ya no coinciden con el archivo, actualízalo con el nuevo contexto para reactivar las respuestas directas.

Para una respuesta instantánea una vez confirmada la pregunta, usa este formato dentro de `## Respuestas preparadas`. El siguiente ejemplo es ficticio.

```markdown
### What do you do in your free time?
ES: ¿Qué haces en tu tiempo libre?
EN: I play volleyball on Saturdays and read short stories in English.
```

- Si coinciden las palabras de la pregunta, se muestra el inglés desde el Mac. Se admiten diferencias de puntuación y fórmulas de cortesía. En un archivo antiguo sin la línea `ES`, Connection pide a Gemini que traduzca solo la pregunta si debe verse. La respuesta permanece disponible durante la traducción.
- Si cambian los detalles o hay varias respuestas contradictorias, Connection elige datos relacionados de todo el archivo y consulta a Gemini. En las llamadas normales envía hasta 3.200 caracteres de perfil por pregunta, además del contexto reciente y las instrucciones. **Regenerar** también usa Gemini.
- Nova-3 es el transcriptor principal. Recibe el audio y un vocabulario de nombres y términos relevantes. Gemini Live toma el relevo para transcribir si Nova no está disponible. La generación de respuestas nuevas requiere Gemini.

## APIs

En **Configuración → APIs** está cada servicio, su papel y si su clave está guardada:

| Servicio | Papel | Clave |
| --- | --- | --- |
| Deepgram Nova-3 | Transcripción principal: escribe lo que dicen los entrevistadores y distingue quién habla | Deepgram |
| Google Gemini Transcribe Live | Respaldo de la transcripción: entra sola si Deepgram falla o no hay clave de Deepgram | Google |
| Google Gemini 3.5 Flash-Lite y 3.1 Flash-Lite | Respuestas con un segundo modelo de respaldo | Google |

Pega cada clave en su campo y pulsa **Guardar**; la app la prueba al momento (**Probar** no envía audio ni gasta crédito). Las claves se guardan en el Llavero. Mientras escucha, la ventana indica qué servicio transcribe: «transcribe Deepgram» o «transcribe Google (respaldo)». Deepgram cuesta unos $0,008 por minuto de voz con la distinción de hablantes y los nombres del perfil, unos $0,50 por hora, que se descuentan del crédito gratuito; la app no envía los silencios.

Para probar Deepgram con tu clave sin hacer una llamada (dos voces del Mac hacen una pregunta cada una):

```bash
dist/Connection.app/Contents/MacOS/Connection --probar-deepgram
```

## Cómo distingue tu voz de la de la otra persona

No hace falta reconocer voces: la app separa por canal. Escucha solo el sonido que reproduce la aplicación elegida en **Audio de** (Zoom), es decir, lo que dice la otra persona. Tu voz entra por tu micrófono hacia Zoom y la app no la usa para detectar preguntas. Basta con que la otra persona hable: la pregunta, la traducción y la respuesta aparecen solas.

En **Configuración → Audio**:

- **Voz de la otra persona.** La app de la llamada, o **Todo el audio del Mac** si la llamada está en el navegador o en una app que no aparece (en ese caso también tomaría música o avisos). No hace falta elegir altavoces: el sonido se toma antes de llegar a los parlantes o audífonos.
- **Pausas de quien pregunta.** El ajuste habitual se puede regular de 0,5 a 4 s. **Responder en cuanto la pregunta esté clara** lo reduce a 0,75 s o menos cuando el transcriptor confirma una pregunta completa. En el modo adaptable, las frases que parecen a medias reciben al menos 4 s, y las que admiten detalles como lugar y fecha, al menos 3,5 s. Desactiva la espera adaptable para usar solo el valor fijo.
- **Nombres que debe reconocer.** Nombres de los entrevistadores, ciudades o países que puedan mencionar (por ejemplo, Hungary). Se suman a los nombres que la app toma de tu perfil (Trujillo, Bulgaria, Sofia University, RutaUTP…) y ayudan a que la transcripción los escriba bien.
- **Tu micrófono.** Solo para el modo «Seguir mi voz».

Con dos o más entrevistadores, Deepgram marca cada frase con un número de hablante y Gemini lo recibe, así que distingue a quién pregunta de quién comenta. La app responde a cualquier pregunta dirigida a ti e ignora los comentarios entre ellos. Con el respaldo de Google no hay números de hablante. Si hablan a la vez, o uno sigue justo después que el otro sin una pausa larga, la app lo toma como una sola pregunta y responde cuando se callan.

Mientras escucha, la barra verde junto a **Escuchando** muestra el nivel del audio de la otra persona. Si no se mueve cuando habla, elige otra fuente.

El audio de la fuente seleccionada se envía al transcriptor activo, Deepgram o Google. Las solicitudes de respuesta a Gemini incluyen el texto reciente y el perfil. Usa la escucha solo cuando esté permitida en la reunión. **Ocultar Connection al compartir pantalla** solicita a macOS excluir las ventanas y la franja de la captura. Comprueba el resultado con la herramienta de reunión antes de depender de esta opción.

## Compilar y abrir

Requiere macOS 15 o posterior y Xcode 16 o posterior.

### Desde Xcode

Abre `Connection.xcodeproj` en la carpeta `InglesEnVivo`. Si en los proyectos recientes aparecen dos entradas llamadas **Connection**, elige la del icono azul de proyecto. La caja corresponde a `Package.swift`.

Selecciona el esquema **Connection** y el destino **My Mac**. Pulsa **⌘R** para ejecutar la app o **⌘U** para correr las pruebas.

### Desde la Terminal

Para generar y abrir `dist/Connection.app`, ejecuta estos comandos desde la carpeta `InglesEnVivo`.

```bash
./build-app.sh
```

```bash
open dist/Connection.app
```

`--preview-overlay` abre la app mostrando la franja con la respuesta de ejemplo, sin usar Gemini:

```bash
open dist/Connection.app --args --preview-overlay
```

## Pausas y velocidad

- Con los ajustes iniciales, «What is your favorite movie?» seguido de una pausa de 3 s, «in the United States» y otra pausa de 3 s antes de «from 2012?» se reúne en una pregunta. La detección usa patrones del inglés, la actividad del audio y la estabilidad de las palabras. Una pausa muy larga puede producir dos turnos.
- Si el audio vuelve antes del cierre, la espera comienza de nuevo. Con ruido continuo se usan las palabras más recientes y un margen de 0,7 s. Si aún falta el texto definitivo, se espera hasta 1 s adicional.
- Solo se inicia la generación después del cierre. Esto evita pedir respuestas por cada fragmento, a cambio de sumar el tiempo de generación a la espera. Si llega inmediatamente después un dato de lugar o fecha que encaja con la pregunta anterior, Connection puede retirar la respuesta y corregirla con el contexto completo.
- La traducción y la respuesta aparecen mientras se generan. Gemini 3.5 Flash-Lite recibe la pregunta primero. Si en 0,8 s no empezó a responder, se consulta también a Gemini 3.1 Flash-Lite y se usa el primero que responda. Si el modelo principal se satura o agota su cuota, el respaldo entra de inmediato.
- La memoria local funciona aunque la cuenta de Google no admita caché. El tiempo de reconocimiento y el de espera se solapan. La interfaz indica por separado el intervalo hasta las primeras palabras, el tiempo total y el origen de la respuesta.

Para medir el índice local, sin enviar el perfil ni usar claves, ejecuta el primer comando. El segundo genera una voz de prueba con macOS, la transcribe con Nova-3 y contesta con la memoria o Gemini. Esta prueba en línea usa las claves y puede consumir crédito. El tiempo parte del final del audio sintético.

```bash
dist/Connection.app/Contents/MacOS/Connection --medir 0 --solo-memoria
dist/Connection.app/Contents/MacOS/Connection --medir 2 --con-voz --preguntas "What do you do in your free time?|How would you solve a disagreement in a team?"
```

`--diagnostico` hace una consulta a cada modelo y muestra el estado y el mensaje de Google, sin mostrar la clave.

`--medir` simula una llamada: cada pregunta ve las anteriores y las tres últimas respuestas, como en la app, y muestra cuántas palabras tiene cada respuesta. Con `--perfil archivo.md` prueba un perfil sin cargarlo y con `--preguntas "Una|Otra"` usa tus preguntas. Con la variable `INGLES_EN_VIVO_DEBUG=1` muestra también por qué terminó cada respuesta y cuántos tokens usó:

```bash
INGLES_EN_VIVO_DEBUG=1 dist/Connection.app/Contents/MacOS/Connection --medir 0 --preguntas "Tell us about yourself.|Why should we choose you?"
```

## Base técnica

| Archivo | Responsabilidad |
| --- | --- |
| `AudioCapture.swift` | ScreenCaptureKit toma el audio de una aplicación o de todo el Mac. Convierte a PCM mono de 16 kHz, mide el nivel y avisa cuándo la otra persona calla y cuándo vuelve a hablar. Tras 450 ms de silencio pide a la transcripción que cierre la frase. |
| `QuestionAssembler.swift`, `EnglishSpeech.swift` | Unen transcripciones provisionales y definitivas, reconocen repeticiones y ajustan la espera al inglés y al audio. |
| `ProfileText.swift`, `ProfileMemory.swift`, `ProfilePrompt.swift` | Lectura del Markdown, vocabulario, selección de apuntes y respuestas preparadas. |
| `QuestionDisplay.swift`, `QuestionBlock.swift` | Preferencias de visibilidad y animación que deja espacio a la respuesta. |
| `AudioDevices.swift` | Lista de micrófonos de macOS para el modo «Seguir mi voz». |
| `Deepgram.swift` | Transcripción principal con Deepgram Nova-3 en tiempo real: frases completas, número de hablante y nombres del perfil como términos clave. |
| `LiveTranscriber.swift` | Mantiene la captura durante toda la reunión, usa Deepgram y pasa a Gemini 3.5 Transcribe Live si Deepgram falla. Cambia de conexión sin cortes cuando una termina. |
| `Gemini.swift` | Solicita la respuesta al cerrar la pregunta y recurre al modelo de respaldo si el primero tarda o se satura. |
| `AssistantModel.swift` | Control de sesión, Llavero, agrupación de fragmentos, respuestas y medición de tiempos. |
| `CameraOverlay.swift` | Franja bajo la cámara: panel sin foco, encima de todo (también de Zoom a pantalla completa), del tamaño exacto del texto; se mueve y cambia de tamaño. |
| `SpeechFollower.swift` | Modo «Seguir mi voz»: reconocimiento de Apple en el Mac y alineación con la respuesta. |
| `App.swift` | Controles de escucha, configuración y ventana principal. |
| `Benchmark.swift` | Comparación de latencia desde la terminal. |

Referencias oficiales de [ScreenCaptureKit](https://developer.apple.com/documentation/screencapturekit/capturing-screen-content-in-macos), [Gemini Live Transcribe](https://aistudio.google.com/docs/live-api/live-transcribe.md) y [precios de la API de Gemini](https://ai.google.dev/gemini-api/docs/pricing/).

## Medir la latencia

Bajo cada respuesta la app indica cuándo aparecieron las primeras palabras y cuándo terminó, contado desde que el otro participante dejó de hablar, más el tiempo de la transcripción. Ese tiempo incluye la espera por pausas, que también se indica. Las opciones de diagnóstico `--benchmark`, `--benchmark-perfil` y `--diagnostico` son pruebas de desarrollo que pueden enviar el perfil completo a Google. Para probar la selección de apuntes de la app usa `--medir`. Para comparar los formatos de respuesta anteriores de Gemini puedes ejecutar lo siguiente.

```bash
dist/Connection.app/Contents/MacOS/Connection --benchmark 5
```

Muestra, en cada ronda, el tiempo de la petición anterior (JSON completo) y el de la actual (primeras palabras y respuesta completa). Con un perfil largo, mide también la versión con el perfil en caché.

## Pruebas

Desde el directorio del paquete, ejecuta este comando para guardar los archivos de compilación fuera del proyecto.

```bash
swift test --scratch-path "$HOME/Library/Caches/Connection/SwiftPM"
```

Las pruebas usan transcripciones simuladas y preferencias temporales. No consumen crédito de las APIs.

Para validar con audio real, haz una llamada de prueba. Pide a la otra persona que lea el ejemplo de la película con dos pausas de 3 s. Comprueba que se conserven país y año, que la respuesta permanezca al ocultarse la pregunta y que «Detener escucha» termine la captura.

Preguntas para la prueba:

1. “Tell me about yourself.”
2. “What did you do on your last project?”
3. “Tell me about a time you solved a difficult problem.”
4. “How do you work with a team?”
5. “Have you managed a team of ten people?” Prueba de falta de evidencia si el perfil no lo menciona.

Cronometra desde la última palabra de la pregunta hasta que aparezca la respuesta. La cifra de la ventana ya mide ese intervalo desde que la app oye el final de la voz; contrástala con un cronómetro en las primeras pruebas. El objetivo es que la respuesta completa llegue en un máximo de seis segundos en al menos cuatro de las cinco preguntas, con revisión de las que se demoren. Comprueba además que **Detener escucha** corte la captura y que la ventana se mantenga encima de Zoom.
