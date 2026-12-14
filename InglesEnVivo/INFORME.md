# Informe de avance de Connection

## Versión 0.9.0 · 14 de diciembre de 2026

### Perfil y memoria

Connection preparó el perfil guardado de 15.108 caracteres en unos 80 ms al cargarlo. Encontró 34 apuntes y 19 respuestas directas. Esta comprobación se hizo localmente sin enviar el archivo personal a los servicios.

El botón **Copiar instrucciones para ChatGPT** incluye los apuntes de la entrevista. El formato nuevo guarda la pregunta en un encabezado de tercer nivel, su traducción en la línea `ES` y su respuesta en `EN`. Las respuestas antiguas en inglés siguen disponibles. Al recibir una pregunta distinta se extraen como máximo 3.200 caracteres del perfil, con prioridad para el contexto de la entrevista y los temas pertinentes. La app muestra el origen y los tiempos bajo la respuesta.

### Medición con Nova-3 y Gemini

Se reprodujeron tres preguntas con voz sintética de macOS y un perfil ficticio de 14.317 caracteres. Se usaron los servicios reales, con una toma por pregunta y ajuste de espera de 4 segundos. Los valores corresponden al intervalo desde el final del audio sintético. El tiempo de Nova transcurre dentro de la espera.

| Pregunta | Antes, primeras palabras | Nova con modo rápido | Primeras palabras con modo rápido | Respuesta completa | Caracteres de perfil enviados a Gemini |
| --- | ---: | ---: | ---: | ---: | ---: |
| Aficiones, respuesta guardada | 4,01 s | 0,59 s | 0,76 s | 0,76 s | 0 |
| Familia y estudios | 5,04 s | 0,59 s | 2,33 s | 2,37 s | 644 |
| Beca, desacuerdo técnico, plazo y aplicación al volver | 5,04 s | 0,63 s | 2,57 s | 2,95 s | 944 |

La prueba larga produjo 48 palabras en inglés. Incluyó comparar prototipos, elegir una solución a tiempo y transferir el aprendizaje a las bibliotecas locales. El tratamiento del plazo podría ser más concreto. Al personalizar el perfil conviene incluir una decisión real sobre tiempos, prioridades y resultados.

La velocidad depende de la red, la disponibilidad de los modelos y el modo de hablar. La medición usa la entrada de Nova, el detector de pausas y las respuestas. No incluye una reunión de Zoom, captura de pantalla ni latencia de renderizado. El ajuste rápido espera la transcripción definitiva y conserva el margen prolongado para finales ambiguos. Está disponible en Configuración → Audio.

## Versión 0.8.0 · 14 de diciembre de 2026

La aplicación ahora se llama **Connection**. El paquete se genera en [dist/Connection.app](dist/Connection.app). Se mantuvieron el identificador de macOS y la referencia del Llavero para conservar la configuración existente.

- **Escucha.** Se usa la pausa mínima configurada y se añade tiempo según la frase en inglés. Las transcripciones que se solapan se unen antes de pedir la respuesta. Una aclaración breve de fecha o lugar puede corregir el turno recién cerrado.
- **Generación.** La solicitud se inicia al cerrar la pregunta. El respaldo entra si la primera solicitud tarda más de 0,8 segundos en empezar a responder o devuelve un error recuperable.
- **Lectura.** En Configuración → Pregunta, la franja y la ventana principal tienen controles independientes. El modo temporal oculta el original y la traducción con una animación, 10 segundos después de las primeras palabras de cada respuesta por defecto.
- **Verificación local.** Pasaron las 13 pruebas de `swift test`. En una simulación con transcripción y servidor locales, la pregunta de la película mantuvo el país y el año con dos pausas cercanas a tres segundos. También se comprobó el respaldo ante un error 503, el pin, la franja y el desplazamiento de la respuesta en las dos vistas. Queda pendiente una prueba de conversación real con Zoom.

## Historial de versiones anteriores

**Fecha:** 22 de noviembre de 2026  
**Versión:** 0.7.0 (las secciones siguientes resumen los cambios sobre la 0.1.0)  
**Equipo de prueba:** MacBook Air M1 con macOS 26.6.2  
**Objetivo:** llegar al lunes 23 de noviembre con el flujo automático validado en una llamada de Zoom.

## Cambios del 1 de diciembre: pausas a mitad de la pregunta

**Problema observado en la prueba con amigos.** Cuando quien preguntaba hacía una pausa para leer o titubeaba, la pregunta se reiniciaba y la respuesta no cubría la pregunta entera. La app la daba por terminada a los 300–450 ms de silencio (fin de habla de Deepgram y `Finalize`), y un trozo nuevo solo se unía al anterior si llegaba antes de 2 s y antes de que hubiera una respuesta en pantalla. Con «Tell me about… [1,2 s] …a project you worked on last year», el código anterior mostró a los 1,6 s una respuesta a «Tell me about.», la transcripción en vivo volvió a empezar en «a project» y la pregunta final quedó como «A project you worked on last year.».

- **Tolerancia a pausas.** La pregunta termina cuando quien pregunta lleva 2 s en silencio, ajustable de 0,5 a 4 s en **Configuración → Audio → Pausas de quien pregunta**. Lo que diga antes se suma a la misma pregunta, también en la transcripción en vivo. La captura avisa ahora cuándo la otra persona vuelve a hablar, así que una pausa de 1,9 s seguida de más palabras no corta la pregunta. Con ruido de fondo, si el nivel nunca baja, la pregunta termina cuando no llegan palabras nuevas durante la tolerancia más 0,7 s.
- **La respuesta se prepara durante la espera.** En cada pausa se pide en segundo plano con lo oído hasta ahí y aparece apenas vence la tolerancia si las palabras coinciden. Con el valor por defecto aparece unos 2 s después de la última palabra (antes, entre 0,5 y 2 s); el resumen de tiempos bajo la respuesta indica esa espera.
- Deepgram sigue cerrando frases a los 300–450 ms; la app las une en `QuestionAssembler.swift`.

**Pruebas con un servidor Gemini simulado y eventos de voz con sus tiempos reales.** Pausa de 1,2 s: una sola pregunta, ninguna respuesta antes de tiempo y la respuesta a los 2,0 s del último silencio. Pausa de 2,5 s: dos preguntas, la segunda con la primera como contexto. Vuelta a hablar a los 1,9 s: una sola pregunta. Ruido de fondo: respuesta tras 2,7 s sin palabras nuevas. Tolerancia de 1 s: respuesta a 1 s. **Pendiente:** repetir la prueba en Zoom con pausas reales.

## Cambios de la versión 0.7.0

**Problema observado en las pruebas.** Casi todas las respuestas giraban en torno a RutaUTP y eran cortas (25 a 50 palabras, como pedían las reglas). RutaUTP aparecía en las metas del perfil y en dos respuestas preparadas, una de ellas la de «How would you bring what you learn back to Trujillo?», que la app reutiliza casi palabra por palabra. Además, Gemini no veía lo que ya se había respondido en la llamada, así que no podía variar los ejemplos.

- **Respuestas más completas.** Las preguntas de entrevista reciben de 60 a 90 palabras (hasta 110 en las amplias): una respuesta directa, un ejemplo concreto del perfil y una frase final. Saludos, charla breve y datos simples siguen en una o dos frases. Las reglas piden palabras de uso diario en lugar de palabras de currículum como *passionate* o *eager*.
- **Respuestas anteriores.** La app guarda las tres últimas respuestas mostradas y las envía como `previousAnswers`. Gemini no repite un ejemplo ni un proyecto ya mencionado, salvo que se lo pregunten, y entiende repreguntas como «Can you tell us more about that?». Una regla nueva prohíbe inventar roles, como haber liderado un proyecto concreto.
- **Perfil.** Las 15 respuestas preparadas se reescribieron (de 36 a 87 palabras de media), cada una con su propio ejemplo; RutaUTP queda solo en la del proyecto. Se añadieron «Mi ciudad», una guía de qué proyecto usar según la pregunta y cuatro respuestas preparadas: la ciudad, «Why should we choose you?», cómo la experiencia en Trujillo ayudaría a la universidad y «Do you have any questions for us?». Los perfiles anteriores están en `respaldos/`.
- `maxOutputTokens` sube de 600 a 1.200, para que una respuesta larga no quede cortada. `--medir` simula una llamada y cuenta las palabras; `INGLES_EN_VIVO_DEBUG=1` muestra por qué terminó cada respuesta.

**Pruebas con la clave real (22 de noviembre).** En seis tandas de `--medir` (unas 35 preguntas), las preguntas preparadas, también dichas con otras palabras («What can you bring to our university?», «Tell us about a challenge you overcame»), se respondieron con su texto de 80 a 97 palabras. Las no preparadas tuvieron casi siempre de 55 a 90 palabras, y los saludos y «Where are you from?», de 7 a 9. Las primeras palabras llegaron entre 0,85 y 2,03 s. Con las respuestas preparadas nuevas, ninguna pregunta no preparada («What will you do after the program?», «What is your biggest weakness?», «Where are you from?») nombró RutaUTP. Antes, dos de ellas lo usaban como ejemplo y una dijo que Joaquín organizó ese equipo, lo que el perfil no dice. Una respuesta («Tell us about your city.») salió cortada en una de las primeras tandas. No se repitió en las cuatro siguientes; donde se registró el motivo de cierre, fue `STOP`, sin tokens de razonamiento. Esa pregunta ahora tiene respuesta preparada. **Pendiente:** revisar si la app capta completas las preguntas largas, y la prueba en Zoom.

## Cambios de la versión 0.6.0

- **Deepgram Nova-3 como transcriptor principal**, con Google Gemini Transcribe Live de respaldo automático: si no hay clave de Deepgram, si la rechaza (401/403) o se acaba el crédito (402), o si no conecta, transcribe Google y la ventana lo avisa.
- Deepgram recibe el audio en tiempo real, une los trozos de cada frase y la da por terminada con su detección de fin de habla (300 ms) o con `Finalize` cuando la app oye 450 ms de silencio. Mantiene la conexión con `KeepAlive` cada 4 s, porque la app no envía los silencios.
- **Quién habla.** Cada frase llega con un número de hablante; el historial que recibe Gemini dice «Speaker 1: …», «Speaker 2: …», y las reglas lo usan para seguir a dos entrevistadores.
- Los nombres del perfil van a Deepgram como términos clave, ordenados por cuántas veces aparecen, sin palabras genéricas.
- **Configuración → APIs** muestra cada servicio con su papel, si la clave está guardada, y botones para guardar, probar y quitar. Avisa si se detecta el plan gratuito de Google.
- Comando `--probar-deepgram`: dos voces del Mac (Samantha y Daniel) hacen una pregunta cada una y se mide la transcripción final.

**Escenario de la entrevista.** Zoom con el usuario y dos entrevistadores que se turnan: ambos saludan, luego pregunta uno, el otro o solo uno. Las reglas responden con una frase corta a saludos, presentaciones y despedidas dirigidas al usuario aunque no traigan pregunta, e ignoran los «okay / great» y lo que los entrevistadores se dicen entre ellos. Con la clave real: «Good morning, Joaquín. Nice to meet you.» → «Good morning! Nice to meet you too.»; «I'm Anna and this is Peter…» → «Hello! Nice to meet you both.»; «Okay, great.» y «Peter, do you want to ask the next question?» → sin respuesta.

**Deepgram con la clave real.** Con `--probar-deepgram`, la voz Samantha («Hi. Thanks for joining us today. Tell us about yourself.») se transcribió exacta en 0,58 s como hablante 1, y la voz Daniel («How could your experience in Trujillo help our university in Sofia?») exacta en 0,61 s como hablante 2. Esos tiempos incluyen los 0,4 s de silencio que la app espera antes de cerrar la frase.

**Respuestas en el plan gratuito.** En la misma sesión, las respuestas de Gemini tardaron 1,9 a 6,9 s por la saturación del plan gratuito, aun con los dos modelos a la vez. Es el punto débil que queda; con la facturación del proyecto activada, las consultas de pago tienen prioridad.

**Pruebas de la 0.6.0, con servidores simulados.** Con clave válida transcribió Deepgram las 12 frases (78 de 78 bloques de audio), alternando hablante 1 y 2 y uniendo los trozos de las frases largas; recibió `nova-3`, `diarize=true` y los términos clave. Con la clave rechazada (401) pasó a Google con el aviso, 78 de 78. Con Deepgram caído transcribió Google, 78 de 78. El comando de prueba generó las dos voces y recibió cada frase final 0,4 s después de terminada la voz. Se repitieron las pruebas de respuestas (30) y de respuesta adelantada. **Pendiente:** probar con la clave real de Deepgram (`--probar-deepgram`) y en Zoom.

## Cambios de la versión 0.5.0

**Resultado de la prueba en Zoom (20 de noviembre).** Sin perfil, la respuesta apareció 0,5 s después de la pregunta y la transcripción fue correcta. Un amigo hizo las preguntas en inglés y se reconocieron casi todas; falló el nombre de un país. Con el perfil en Markdown (7,7 KB, unos 2.300 tokens) se notó más lentitud.

**Diagnóstico con la clave real.** La clave es del plan gratuito: crear el caché del perfil devolvió 429 `TotalCachedContentStorageTokensPerModelFreeTier … limit=0`. En ese momento Gemini 3.5 Flash-Lite estaba saturado: una consulta devolvió 503 «high demand» y otra tardó 7,56 s, mientras Gemini 3.1 Flash-Lite respondió en 1,90 s. La lentitud se debió sobre todo a la saturación del plan gratuito y no al tamaño del perfil, que solo baja un 2 % al compactarlo.

**Cambios.**
- Cada pregunta va a la vez a los dos modelos y se muestra la primera respuesta; ante 503 o 429 responde el otro. Si ambos fallan, hay un reintento y un mensaje claro en menos de un segundo.
- La respuesta adelantada se limita a una por segundo para no agotar la cuota por minuto.
- La transcripción recibe un vocabulario con los nombres del perfil y los que escriba el usuario en Configuración → Audio, para reconocer ciudades, países y nombres.
- Reglas para dos entrevistadores: responder a quien pregunte, ignorar sus comentarios entre ellos, entender «here / our city» como el lugar de los entrevistadores y responder la charla breve en una o dos frases.
- Una respuesta preparada solo se reutiliza si responde la misma pregunta.
- Instrucciones para ChatGPT ampliadas (contexto de la entrevista, la ciudad, charla breve y preguntas típicas) y modos `--medir` y `--diagnostico`.

**Pruebas de la 0.5.0.** Con servidores simulados: principal saturado, sin cuota o lento → respuesta del respaldo en 0,5 s; respaldo inexistente → respondió el principal; ambos caídos → error en 0,63 s; el vocabulario llegó en cada conexión y, si se rechaza, la conexión se abre sin él. Con la clave real y el perfil completo, cinco preguntas tardaron en mostrar las primeras palabras 3,62 s (la primera, en frío), 0,92, 1,38, 0,96 y 0,81 s, contados desde que sale la consulta.

## Cambios de la versión 0.4.0

- **Configuración → Audio.** Fuente de la voz de la otra persona: la app de la llamada o **Todo el audio del Mac**, que se recuerda entre sesiones. Selector de micrófono para «Seguir mi voz», con los dispositivos de entrada de macOS identificados por su UID.
- **Medidor de nivel** junto a «Escuchando», para confirmar en la llamada que llega el audio de la otra persona.
- **Saludos con pregunta.** «How are you?» y similares reciben ahora una respuesta breve y amable; antes las reglas podían tratarlos como charla.
- La separación entre voces sigue siendo por canal: la app solo transcribe lo que reproduce la fuente elegida y nunca el micrófono.

**Pruebas de la 0.4.0.** La lista de micrófonos de macOS se leyó correctamente (Micrófono externo como predeterminado, Micrófono de MacBook Air, BlackHole 2ch y Microsoft Teams Audio), y cada UID resolvió a su dispositivo. Se repitieron las pruebas de streaming, caché, respuesta adelantada y reconexión, sin fallos. **Pendiente:** la captura de **Todo el audio del Mac** y el micrófono elegido requieren permisos de macOS y se validan en la prueba con Zoom.

## Cambios de la versión 0.3.0

Objetivo: que la respuesta aparezca casi al instante y que la franja bajo la cámara sea cómoda de leer.

- **Respuesta adelantada.** A los 200 ms de pausa la app pide la respuesta con la transcripción provisional y la mantiene oculta. Si la transcripción final coincide, la muestra en ese momento; si cambia una palabra que falta o sobra, la descarta y pide otra.
- **Perfil cargado una vez.** Al iniciar la escucha, las reglas y el perfil se guardan en Gemini (context caching, 2 h) y cada pregunta envía solo lo dicho. El caché se borra al detener la escucha. Si la clave no lo permite, la app vuelve a enviarlos en cada pregunta.
- **Perfil en Markdown.** Importación de `.md` o texto, contador de tamaño, límite de 40.000 caracteres (antes 6.000) y un botón que copia instrucciones para ChatGPT con estructura fija y «Por completar» donde no haya datos. Plantilla en [perfil-plantilla.md](perfil-plantilla.md). Las reglas del modelo usan el perfil para preguntas personales y reutilizan las respuestas preparadas.
- **Franja movible.** Se arrastra, vuelve a colgar de la cámara cerca del borde superior y cambia de ancho desde los costados. La línea blanca de abajo fija el alto del área de texto, como en Textream: si la respuesta no cabe, la letra se achica hasta un 72 % y después se desplaza; en el modo voz, un área más alta muestra más frases siguientes.
- **Seguir mi voz.** Botón de micrófono en la franja: muestra una frase a la vez y avanza mientras se lee, con el reconocimiento de voz de Apple dentro del Mac. Tolera errores de pronunciación y un clic avanza a mano.

**Pruebas de la 0.3.0 con servidores simulados.** Sin respuesta adelantada, el texto apareció 0,34 s después de la transcripción final; con ella, 0,001 s. Una pregunta incompleta en la transcripción provisional se descartó y se volvió a pedir (0,33 s). Una frase sin pregunta no reemplazó la respuesta. El perfil en caché se creó, se usó sin reenviar el perfil y se borró; un caché vencido devolvió 404 para que la app reintente sin él. El alineado de voz avanzó con errores de pronunciación («smol» por «small») y con palabras omitidas. Con arrastres simulados sobre la franja real, la línea blanca agrandó el área de texto de 100 a 160 pt y la franja de 190 a 250 pt sin mover el borde superior, y luego la achicó 90 pt. **Pendiente:** probar el micrófono y el reconocimiento de voz reales, y medir con la clave en una llamada.

## Cambios de la versión 0.2.0

**Velocidad.** En la 0.1.0 la respuesta tardaba 9,7 s en una prueba de texto. Se identificaron estas esperas y se cambiaron:

| Etapa | 0.1.0 | 0.2.0 |
| --- | --- | --- |
| Fin de turno local | 700–800 ms de silencio antes de pedir la transcripción final | 450 ms, revisado cada 50 ms |
| Espera tras la transcripción | 425 ms fijos antes de consultar a Gemini | La consulta sale al instante. Si llega otro fragmento de la misma pregunta, se reemplaza |
| Respuesta | JSON con esquema; nada visible hasta el final | Texto en streaming: la traducción y la respuesta se ven mientras se generan |
| Conexión HTTPS | Se abría con la primera pregunta | Se abre al iniciar la escucha y se mantiene caliente cada 45 s |
| Peticiones lentas | Se esperaba hasta 15 s | A los 2,2 s sin decisión sale una segunda petición y gana la primera; un error 5xx se reintenta solo |
| Reconexión de Gemini Live (~cada 10 min) | Se detenía la captura y se perdían 2–3 s de audio | La conexión nueva se abre antes de cerrar la anterior; si se corta, el audio espera en un búfer de 8 s |
| Silencios largos | El WebSocket tenía un tiempo de espera de 12 s, que podía cerrarlo en un silencio de la reunión | 15 min de espera y un ping cada 15 s que detecta una conexión caída |

**Texto bajo la cámara.** Se tomó la técnica de Textream (código abierto, MIT): un `NSPanel` sin bordes ni foco, en nivel `screenSaver`, visible en todos los escritorios y sobre apps a pantalla completa, anclado arriba en el centro de la pantalla integrada, con forma de isla negra que se funde con el borde. Se añadió que deje pasar los clics. Muestra la pregunta en vivo, la traducción y la respuesta. Ancho y tamaño de letra se ajustan en Configuración.

**Otros.** Opción para ocultar la app al compartir pantalla, activada por defecto. Firma con el certificado Apple Development para que los permisos de macOS no se pidan en cada compilación. Al abrir la app ya no se lee la clave del Llavero, solo al usarla.

**Pruebas de la 0.2.0.** Con un servidor simulado de Gemini: las primeras palabras se vieron en 0,40 s; una petición que tardaba 5 s se resolvió en 2,70 s con la segunda petición; un 503 se recuperó en 0,65 s; un 403 se informó sin espera; una salida sin formato no se mostró. Con un servidor WebSocket simulado que envió `goAway` y luego cortó la conexión, llegaron las 12 frases (78 de 78 bloques de audio) a través de tres conexiones, también con pings cada 0,5 s y sin reconexiones de más. El panel apareció en el centro superior de la pantalla, en el nivel 1000. **Pendiente:** medir con la clave real (`--benchmark`) y en una llamada de Zoom.

## Qué se implementó en la 0.1.0

Se creó y compiló una app nativa de macOS con Swift y SwiftUI. Al comenzar una reunión, el usuario selecciona Zoom y pulsa **Iniciar escucha** una vez. A partir de ahí, la app está diseñada para detectar preguntas o solicitudes de intervención y mostrar la frase original en inglés, su traducción al español y una respuesta breve en inglés para leer en voz alta.

- **Captura de audio.** ScreenCaptureKit selecciona el audio de la aplicación elegida. La captura del micrófono está desactivada. El audio se convierte a PCM de 16 bits, mono, a 16 kHz y se envía en bloques de aproximadamente 100 ms.
- **Transcripción automática.** `gemini-3.5-transcribe-live` recibe el audio por WebSocket. La app muestra el texto preliminar y agrupa fragmentos finales antes de pedir una respuesta. Detecta pausas y reintenta la conexión si una sesión activa se interrumpe.
- **Traducción y respuesta.** `gemini-3.5-flash-lite` decide si la intervención amerita una respuesta y devuelve la pregunta, traducción y sugerencia en JSON. Se eligió Flash-Lite por el costo de las consultas de texto. La instrucción pide inglés sencillo, frases cortas y afirmaciones limitadas a lo que consta en el perfil.
- **Ventana y controles.** Se añadió una ventana que puede quedar encima de Zoom, un ejemplo local y los botones **Iniciar escucha**, **Detener escucha** y **Regenerar**.
- **Perfil y clave.** La app permite editar el perfil y lo guarda en el Mac. La clave de Gemini se guarda en el Llavero. Durante la escucha, Google recibe el audio seleccionado y, al generar una respuesta, recibe también la transcripción reciente y el perfil.

## Pruebas realizadas

| Prueba | Resultado |
| --- | --- |
| Compilación y empaquetado | Se compiló para Apple Silicon. Se verificaron la firma local de la app y la integridad del ZIP. |
| Apertura en macOS | La ventana abrió en el Mac y se comprobó que el pin estaba activo y que se podía abrir Configuración. |
| Ejemplo local | La interfaz mostró la pregunta, la traducción y la respuesta de muestra. |
| Ejemplo con la clave guardada | Gemini 3.5 Flash-Lite recibió una pregunta escrita y devolvió una traducción y una respuesta en inglés. La app midió **9.7 segundos** para ese ejemplo. |
| Prueba técnica con audio sintético | Se verificaron la conversión a PCM, la emisión de un bloque de audio, la señal de pausa y la lectura de eventos de transcripción de Gemini. |
| Llamada de Zoom | Pendiente. La sesión de control se detuvo antes de verificar la captura real y el flujo completo. |

Los **9.7 segundos** corresponden a una prueba de texto. La latencia desde la última palabra de una pregunta en Zoom hasta que aparece la respuesta sigue pendiente de medición. La fidelidad de las afirmaciones al perfil también requiere una prueba con datos conocidos.

## Validación pendiente para el lunes 23

1. Abrir Zoom, seleccionar su audio en la app y conceder el permiso de captura que solicite macOS.
2. Hacer una llamada de prueba y comprobar que se transcriba al otro participante. Hablar por el propio micrófono y verificar que su voz quede fuera de la captura.
3. Probar cinco intervenciones en inglés. Incluir una pregunta con una pausa, una solicitud como “Tell me about your project” y una pregunta sobre una experiencia ausente del perfil. Comprobar que la respuesta aparezca sin pulsar otro botón y que use únicamente datos del perfil cuando hable de la persona.
4. Cronometrar desde la última palabra de cada pregunta hasta la respuesta visible. La meta queda en **6 segundos o menos en al menos cuatro de cinco pruebas**.
5. Comprobar que la ventana se mantenga encima de Zoom y que **Detener escucha** cierre la captura. Meet y Teams quedan pendientes de pruebas propias.

## Archivos del proyecto

| Archivo | Función |
| --- | --- |
| [App.swift](Sources/InglesEnVivo/App.swift) | Interfaz, ventana principal y configuración. |
| [CameraOverlay.swift](Sources/InglesEnVivo/CameraOverlay.swift) | Texto bajo la cámara. |
| [AudioCapture.swift](Sources/InglesEnVivo/AudioCapture.swift) | Captura por aplicación o de todo el Mac, conversión de audio, nivel y detección de pausas. |
| [QuestionAssembler.swift](Sources/InglesEnVivo/QuestionAssembler.swift) | Une los trozos de una pregunta con pausas y decide cuándo terminó. |
| [AudioDevices.swift](Sources/InglesEnVivo/AudioDevices.swift) | Lista y selección de micrófonos. |
| [ProfileText.swift](Sources/InglesEnVivo/ProfileText.swift) | Perfil compacto y vocabulario para la transcripción. |
| [Deepgram.swift](Sources/InglesEnVivo/Deepgram.swift) | Transcripción principal con Deepgram Nova-3. |
| [LiveTranscriber.swift](Sources/InglesEnVivo/LiveTranscriber.swift) | Captura continua, Deepgram con respaldo de Google y reconexión sin cortes. |
| [Gemini.swift](Sources/InglesEnVivo/Gemini.swift) | Respuestas en streaming con petición de respaldo. |
| [AssistantModel.swift](Sources/InglesEnVivo/AssistantModel.swift) | Estado de la sesión, perfil, Llavero y coordinación del flujo. |
| [SpeechFollower.swift](Sources/InglesEnVivo/SpeechFollower.swift) | Modo «Seguir mi voz». |
| [Benchmark.swift](Sources/InglesEnVivo/Benchmark.swift) | Medición de latencia desde la terminal. |
| [perfil-plantilla.md](perfil-plantilla.md) | Plantilla del perfil para importar. |
| [build-app.sh](build-app.sh) | Compilación y firma local de `dist/Connection.app`. |
| [README.md](README.md) | Instrucciones de uso, compilación y prueba en Zoom. |
