# SIC Asistente local

Proyecto experimental de asistencia para cursos de video: Chrome, JavaScript, Python y Groq.

## Componentes
- `console/SIC_Prueba_Consola.js`: prueba F12, modo de extracción por defecto, transcripción manual autorizada.
- `extension/`: adaptación de la prueba de consola, con captura de la interfaz pública de YouTube y respaldo manual. No es una versión certificada.
- `bridge/sic_puente_v2.py`: servidor local Windows (Python y PowerShell), escucha exclusivamente en 127.0.0.1:8765.
- `tests/core.test.cjs`: pruebas sintéticas de las funciones puras.

## Uso
En PowerShell configura `GROQ_API_KEY` de forma segura en la sesión y ejecuta `python bridge/sic_puente_v2.py`. Carga `extension/` como extensión descomprimida solo cuando la política de Chrome lo permita. Desactiva las versiones anteriores. La extensión empieza en modo de extracción: no selecciona, no envía ni consulta Groq en ese modo. Solo desactívalo si el curso permite explícitamente la automatización de evaluaciones y el envío de material al proveedor externo.

## Validación
Ejecuta `node tests/core.test.cjs`, `node --check extension/panel.js`, `node --check extension/worker.js`, `node --check extension/youtube.js` y `python -m py_compile bridge/sic_puente_v2.py`. Pendientes: validar pestaña de cuestionario, scroll virtual de Flutter, distintos formatos y números de alternativas, transcripciones disponibles, identidad de las selecciones, resultados, navegación entre clases y recuperación tras recarga. No se deben declarar aprobadas pruebas reales que no se han realizado.

## Seguridad
No guardar claves, preguntas, respuestas, transcripciones, datos de estudiantes ni enlaces privados en este repositorio público. No activar facturación ni eludir controles de acceso. Se preserva el límite local de consultas y la comprobación de origen del puente. Se detiene ante captura incompleta o ausencia de evidencia. No hay garantía de disponibilidad gratuita permanente.

## Recuperación 0.4.0 (desarrollo)
- Los puntos de control viven en sessionStorage local de la pestaña. No contienen preguntas, respuestas, transcripciones ni claves. Una prueba de extracción activa se reanuda una vez tras recargar la misma clase. Una ejecución con efectos requiere pulsar Iniciar de nuevo y confirmar autorización; nunca se reenvía una evaluación cuyo envío anterior sigue incierto. Los puntos de control caducan a las 24 h; tras cerrar la pestaña pueden perderse.
- Reintento de extracción completo una vez y consultas de IA con máximo dos reintentos solo ante 429/502/503/504 (red: uno). 401/403 y límite local no se reintentan; se mantiene el límite de 90 consultas por ejecución y 100 por sesión del puente. El servidor sigue siendo la versión 2 compatible.
- Diagnóstico descarga JSON local con etapa, código y contadores, no contenidos ni identificadores. El botón Versión consulta solo metadatos del manifiesto de esta rama y ofrece el repositorio; no ejecuta ni instala código remoto. Chrome exige recargar/actualizar la extensión local explícitamente cuando cambia el paquete.
- La selección se detiene si una alternativa coincide con otra pregunta. Esto reduce el riesgo de clics ambiguos, pero no soluciona la falta de indicadores fiables de Flutter. No se ha probado un recorrido de extremo a extremo.
- Ejecutar además `node tests/recovery.test.cjs`. Los tests son de lógica pura y verificaciones estáticas, no una reproducción real de Flutter.

### Corrección 0.4.1
Se activa el placeholder de accesibilidad de Flutter aunque se encuentre fuera del viewport y se espera a que aparezcan controles reales. Se reintenta abrir Cuestionario y comenzar únicamente hasta detectar preguntas o un resultado. Se conservan los checkpoints 0.4.0, incluido un envío incierto. Prueba sintética de activación incluida; pendiente validación real.

### Corrección 0.4.2
La detección de cuestionario rechaza el cuadro de comentarios visible y requiere encabezados numerados con señales adicionales de alternativas o envío. Si no se confirma la apertura, se detiene antes de recorrer la página. Los candidatos de desplazamiento deben intersectar la posición de una pregunta o control del cuestionario: se excluye el panel lateral de clases. Pruebas sintéticas de regresión para comentarios, clases laterales y geometría. Todavía no validado en Flutter real.

### Corrección 0.4.3: redimensionamiento de ventana
Se observa el viewport, se espera un segundo de estabilidad y se vuelven a localizar controles. Cambios durante apertura/extracción de la misma clase permiten hasta tres reintentos. Cambios durante selección, análisis, navegación o confirmación detienen la ejecución sin repetir envíos inciertos. Pruebas sintéticas incluidas; pendiente validar con Innovacien real.

### Corrección 0.4.4
Admite encabezados de preguntas con número y texto separados por saltos de línea, incluso cuando Flutter no expone roles radio. Requiere pestaña de cuestionario y ausencia de comentarios como señal alternativa. Reconoce el botón final aunque esté deshabilitado y, si no hay contador, solo infiere cantidad con final visible y numeración contigua. Compacta el panel durante apertura/extracción. Pruebas sintéticas sin material real. Validación de navegador pendiente.

### Corrección 0.4.5: desplazamiento y captura incremental
La extracción observa tanto etiquetas visibles como las que expone el árbol semántico, combina ventanas solapadas y descarta preguntas completas contradictorias. Prueba primero contenedores de desplazamiento semántico Flutter y después eventos wheel dirigidos a la zona del cuestionario, comprobando el cambio real de etiquetas. Si el motor ignora todos los intentos, conserva la captura durante hasta 180 segundos y permite el desplazamiento normal del usuario sin pegar más código. La selección y el envío siguen sujetos a las protecciones y autorización existentes. Pruebas sintéticas de ventanas solapadas, conflictos y desplazamiento inverso; no equivalen a una prueba de navegador real. No se incluye material del curso.

### Corrección 0.4.6
Recupera el recorrido directo por scrollTop de contenedores desplazables usado en las pruebas previas. Prioriza los contenedores con señales de cuestionario, permite los que no intersectan un encabezado recortado y excluye el listado lateral identificado. Ejecuta primero este recorrido y luego el método alternativo previo. Se elimina el modo que esperaba desplazamiento manual. Si no alcanza una captura completa se detiene, no envía nada. Pruebas sintéticas de clasificación; pendiente navegador real. No se habilita depuración remota ni se modifica la política de Chrome.

### Corrección 0.4.7
Minimiza automáticamente el reproductor después de activar accesibilidad y antes de abrir o recorrer Cuestionario. Comprueba que aparezca Mostrar/Maximizar/Expandir video para confirmar la acción y evita alternar un reproductor que ya estaba minimizado. Conserva un ID de video solo si se identificó inequívocamente en la clase actual. Si no se confirma la minimización, no la da por realizada. Pruebas sintéticas de transición, idempotencia y ausencia de respuesta; falta validación en Innovacien.

### Corrección 0.4.8
Con el video minimizado, reduce el tamaño de desplazamiento y separa las capturas visibles de las semánticas. El registro de preguntas completas persiste durante el recorrido y no depende de las ventanas que continúan en memoria. Permite solapamiento de una etiqueta larga única, exige cuatro alternativas distintas delimitadas por la siguiente pregunta consecutiva o el final, conserva conflictos en vez de sobrescribirlos y muestra números faltantes al detenerse. Pruebas sintéticas de pérdida de ventana, solapamiento único, conflicto y límites de pregunta. Pendiente validación real; no contiene material del curso.

### 0.4.9 (solo extensión): prueba de transcripción automática
La extracción real 20/20 sin conflictos fue reportada por el usuario con la versión 0.4.8 y CI 46842395007. Se conserva el archivo de consola 0.4.8 y el mecanismo de extracción. La extensión añade un botón Probar transcripción que no consulta Groq, selecciona ni envía respuestas. Identifica el video mediante enlaces/reproductores accesibles y recursos nuevos del navegador; si hay ambigüedad, se detiene. Abre una pestaña inactiva de YouTube, utiliza Mostrar transcripción de la interfaz normal, acumula segmentos con tiempo, comprueba identidad, cobertura aproximada y estabilidad, y cierra únicamente la pestaña creada. Si no hay subtítulos accesibles, faltan segmentos, existe un bloqueo o se agota el tiempo, no solicita pegar texto ni elude restricciones. La cobertura por timestamps es una heurística conservadora, no certifica la transcripción literal. La consola no puede leer otra pestaña y se mantiene sin cambios. Pruebas sintéticas de identidad, cobertura y cierre de pestaña; falta comprobar la interfaz real de YouTube y el curso. Referencias: https://support.google.com/youtube/answer/15930243 y https://developer.chrome.com/docs/extensions/develop/concepts/messaging .

### 0.4.10 (extensión)
El usuario confirmó extracción 20/20 con la extensión 0.4.9; la identificación de video falló pese a que el reproductor comenzó a funcionar. Añade el permiso explícito webNavigation para consultar exclusivamente los marcos de la pestaña Innovacien que solicita la identificación, en ese momento. No registra navegación global, no accede a cuerpos de solicitudes, no usa depuración remota ni altera restricciones de Chrome. Se exige misma URL de clase y un ID único estable durante tres muestras. Se mantiene el reproductor abierto durante la identificación, se restaura su estado al terminar, y no se reutiliza un ID anterior como prueba. Si Chrome no autoriza el permiso, se detiene. No se cambia la extracción. Pruebas de marcos, origen, ambigüedad y cambio de clase; pendiente validar en navegador. https://developer.chrome.com/docs/extensions/reference/api/webNavigation

### 0.4.11 (candidato)
Detecta también marcos YouTube /embed/ sin ID en la URL, consultando los enlaces normales del título del reproductor mediante un script aislado en ese marco. Se verifica clase, marco y unicidad; un marco sin resolver impide usar un candidato ambiguo. En modo de extracción, Iniciar prepara un TXT local con preguntas y transcripción; Probar transcripción descarga solo la transcripción. No se agregan consultas externas, selección ni envío en ese modo. Requiere recargar la extensión y validar los nuevos permisos de sitio si Chrome los solicita. Pendiente comprobación real con Innovacien.

### Actualizador Windows (candidato, componente separado)
`tools/SIC-Actualizar.ps1` se instala una sola vez con `-Mode Install`. Usa la carpeta ya cargada en Chrome (la del snapshot 626027b... en Descargas; para otro destino pasar `-ExtensionPath` con la ruta exacta). Registra una tarea del usuario, sin administrador, que comprueba cada cinco minutos **cuando no existe ningún proceso chrome.exe**. Chrome debe estar cerrado durante la comprobación y aplicación; no se cierra ni se fuerza una recarga de pestañas. Si los procesos en segundo plano siguen activos se difiere. Al abrir Chrome de nuevo se relee la extensión; los nuevos permisos pueden requerir aceptación explícita.

El canal fijo es `dev/sic-asistente`; solamente se descarga su HEAD exacto si el último workflow Local checks de push para ese SHA concluyó con éxito. La 0.4.11 tiene un bootstrap fijo que verifica el run aprobado del PR #2. Los cambios que permanezcan en ramas/PR de desarrollo no se instalan por estar en GitHub; deben llegar al canal y superar CI. La versión del manifiesto debe subir (no se realizan downgrades). No se modifica main ni se autoaprueban PR. No se necesita token GitHub, Groq o Python. Se usa HTTPS, commit inmutable, árbol Git y comprobación tamaño/hash Git blob de cada archivo; se rechazan rutas inseguras, enlaces y paquetes incompletos. El cambio usa carpetas hermanas y conserva un respaldo; si un proceso se interrumpe después de apartar la carpeta original, el siguiente chequeo con Chrome cerrado restaura el respaldo. No se alteran políticas de Windows/Chrome ni se abre depuración remota. El actualizador no se auto-reemplaza.

Consultar el estado: `& "$env:LOCALAPPDATA\SIC-Asistente-Updater\SIC-Actualizar.ps1" -Mode Status`. Desactivar tarea: mismo comando con `-Mode Uninstall` (mantiene extensión, respaldo y archivos locales). El log local está en `%LOCALAPPDATA%\SIC-Asistente-Updater\actualizacion.log`. No registra material de clases ni claves. Revisar el script antes de instalarlo y respetar la política de ejecución vigente. Si la política de Windows bloquea el script, no se debe deshabilitar. SelfTest verifica hashes, rutas y condiciones CI, no registra tareas ni descarga contenido. Pendiente comprobar el registro de la tarea y la recarga real en el Windows del usuario.
