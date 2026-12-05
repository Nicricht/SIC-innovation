# AGENTS.md — SIC Asistente

## Alcance y objetivo
Estas instrucciones rigen el repositorio completo. El objetivo es desarrollar una automatización integral, reproducible y verificable, con una única acción inicial, para el desafío técnico de Innovacien, además de conservar las funciones de estudio existentes.

- El entorno del desafío puede ser la propia plataforma Innovacien, exclusivamente en los cursos y cuestionarios expresamente habilitados por su responsable para pruebas de automatización. No se exige una plataforma simulada como entorno final cuando la autorización específica permite usar la plataforma real.
- El objetivo técnico incluye detección de clases, extracción y organización de transcripciones, apertura y captura de cuestionarios autorizados, selección de contexto relevante, integración con IA, identificación de alternativas, selección y envío en pruebas autorizadas, comprobación del resultado de la prueba, avance entre clases habilitadas, recuperación y evidencias. Para las pruebas automatizadas locales se podrán usar datos y cuestionarios sintéticos.
- Antes de habilitar interacciones que cambien el estado de la plataforma, identificar el curso/cuenta de prueba, confirmar el alcance de su autorización y registrar evidencia mínima de ese alcance sin publicar correos privados, credenciales ni contenido del curso. Las evaluaciones académicas ordinarias y los cursos no habilitados quedan fuera; no registrar progreso académico ficticio ni obtener acreditaciones por sustitución del trabajo del estudiante.
- Mantener un modo de estudio no invasivo por defecto y separar el modo de prueba autorizado mediante controles explícitos de alcance. No eludir controles de acceso, límites ni protecciones de la plataforma; detener la ejecución ante destinos ambiguos o no autorizados.
- Priorizar velocidad, reducción de tokens, almacenamiento local ordenado, idempotencia y recuperación; documentar resultados comprobados y limitaciones. Las pruebas sintéticas no equivalen a una certificación de funcionamiento en la plataforma real.

### Confirmación de alcance y continuidad (2026-12-05)
- El usuario declara que todas las clases del entorno del desafío están habilitadas para pruebas de automatización, incluida la clase 10, actualmente en diagnóstico. Esta declaración se registra como información proporcionada por el usuario, no como verificación independiente de autorización por Innovacien.
- Reutilizar la confirmación registrada: no repetir preguntas de autorización para un mismo entorno cuyo alcance e identidad ya hayan sido establecidos. Ante cambios de entorno, discrepancias o ausencia de identificación suficiente del laboratorio, mantener los controles de alcance existentes. La declaración no convierte evaluaciones académicas ordinarias en pruebas autorizadas ni permite registrar progreso académico ficticio.

### Regla funcional de Groq en el desafío
- En el modo de prueba autorizado, Groq recibe las preguntas de prueba y el contexto relevante de las transcripciones, analiza las alternativas y devuelve un JSON estructurado con las respuestas identificadas y su fundamento. El motor no debe sustituir ese objetivo por la generación de apuntes o ejercicios nuevos. El modo de estudio conserva su finalidad independiente.
- El flujo debe ser de una sola acción inicial dentro del alcance permitido. No exigir pasos manuales repetitivos de diagnóstico durante el uso normal; conservar los controles de autorización, privacidad, presupuesto y recuperación.
- La declaración del objetivo técnico no equivale a registrar un curso o cuenta como autorizados. Las pruebas sintéticas pueden desarrollarse y ejecutarse sin datos reales; las interacciones con evaluaciones académicas ordinarias quedan excluidas.

## Regla obligatoria: actualizar desde GitHub
- Leer este archivo antes de cada cambio. Revisar las ramas, PR, manifest y estado de CI reales; no asumir que la rama publicada coincide con la versión instalada.
- El usuario ya dispone de SIC-Actualizar.ps1 y de la tarea de Windows "SIC Asistente - Actualizador". No pedir una nueva instalación, descargas manuales, copiar archivos, cargar extensiones descomprimidas ni crear extensiones paralelas para actualizaciones ordinarias.
- F12 se reserva para diagnósticos concretos o pruebas de prototipos cuando no existe una alternativa automatizada. Documentar en GitHub lo que funcionó y lo que falló, sin guardar material de clase, identificadores privados, tokens ni credenciales.
- Ejecutar personalmente los pasos disponibles en GitHub; no trasladar al usuario acciones que el agente puede realizar. No afirmar trabajo futuro o en segundo plano sin un mecanismo real.

## Flujo de desarrollo y publicación
1. Identificar la versión instalada y el canal de distribución `dev/sic-asistente`. Comparar el historial y conservar las funcionalidades existentes; no sobrescribir trabajo ajeno ni retroceder versiones.
2. Implementar cambios pequeños en una rama de trabajo. Agregar pruebas de regresión, registrar evidencia y revisar diferencias. Usar PR para revisión; no tocar main para cambios de producto sin autorización.
3. Incrementar la versión de extension/manifest.json por encima de la instalada y la publicada para una nueva distribución funcional; mantener cualquier constante de versión coherente. No incrementar por cambios exclusivamente documentales.
4. Ejecutar pruebas locales disponibles y CI (workflow Local checks, ID 437954689). Verificar resultados para el SHA exacto. No publicar si hay pruebas fallidas, incompletas, conflictos o regresiones.
5. Integrar únicamente cambios revisados y autorizados en `dev/sic-asistente`, sin force-push. Verificar CI de evento push exitoso para la cabeza exacta de ese canal: el actualizador no instala candidatos sin ese control. Un CI de PR o de otra rama no basta. No desactivar ni eludir los controles del actualizador.
6. Distribuir mediante el actualizador existente. Desde la migración del host 0.4.28, consulta cada minuto el manifest público para omitir versiones sin cambios, y verifica CI antes de preparar cualquier actualización. El botón solicita preparación inmediata al host compatible antes de verificar la inactividad y aplicar. Los hosts anteriores mantienen su comportamiento de cinco minutos hasta la migración. Mantener validación de hashes, rutas, tamaños, bloqueo concurrente, copia de recuperación y privilegios limitados. Hasta 0.4.14 inclusive, la recarga en vivo requiere que no haya pestañas del curso abiertas. Desde 0.4.15, permitir pestañas abiertas únicamente cuando todas las instancias del panel confirmen la misma versión e inactividad, sin trabajos activos ni exportación local en curso; aplazar si no hay confirmación. Desde 0.4.29, las pestañas descartadas por Chrome (sin documento en ejecución) no requieren respuesta; confirmar nuevamente su estado antes de aplicar. Las pestañas cargadas sin respuesta o con versión distinta siguen bloqueando, con un diagnóstico y un botón para localizarlas a petición del usuario. El botón Actualizar ahora utiliza los mismos controles. No cerrar Chrome ni recargar automáticamente una página; después de actualizar, avisar que las funciones nuevas requieren refrescar la pestaña cuando el usuario decida. Nunca eludir la protección de trabajo activo.
7. Comprobar la versión en el canal, CI, instalación local y funcionamiento real. Si no se tiene acceso al equipo, solicitar solamente la mínima evidencia imprescindible (versión visible o registro), sin declarar éxito local no verificado.

## Diagnóstico y recuperación
- Distinguir implementado, CI aprobado, publicado, descargado, instalado y probado en Chrome. Comunicar SHA, versión, rama y enlace a CI o PR.
- Si aparece HTTP 403, comprobar causa y límites de API, respetar reintentos y aplazamiento; no saltar controles ni exponer credenciales.
- Conservar copias y registros; preferir recuperación segura ante fallos. No modificar políticas de ejecución, permisos administrativos o configuración de seguridad de Windows para facilitar la instalación.
- Si es imposible completar un paso, indicar el bloqueo concreto y la acción mínima necesaria. No pedir al usuario que espere por trabajo que no está ejecutándose.

## Criterio de finalización
Una actualización no está terminada solo porque exista un commit, un PR o CI verde. Debe estar en el canal autorizado con CI push exitoso, instalada y validada en Chrome, o bien declararse explícitamente qué comprobación falta. Para tareas de documentación basta verificar el archivo publicado; no distribuir una nueva versión por ello.
