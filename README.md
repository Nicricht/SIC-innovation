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
