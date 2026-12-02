# SIC Asistente local

Proyecto de asistencia para cursos de video, con Chrome, JavaScript, Python y Groq. Estado: experimental; no validado de extremo a extremo en el sitio real.

## Seguridad y alcance

- No publicar claves API, transcripciones, preguntas, respuestas ni datos de estudiantes.
- La clave `GROQ_API_KEY` permanece en el entorno local. No activar facturación.
- Solo usar automatización de evaluaciones y procesamiento externo si están autorizados por el curso y la organización.
- No eludir restricciones de navegador ni de servicios.
- No enviar evaluaciones si la captura o verificación está incompleta.

## Desarrollo

La versión de consola permite verificar la extracción antes de cargar la extensión. El puente local utiliza PowerShell en Windows para llamar a Groq, con un límite de consultas por sesión. Las pruebas locales no sustituyen la validación real de navegación, transcripciones y selecciones.
