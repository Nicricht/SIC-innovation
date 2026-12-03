# Prueba local de inicio de cuestionario de práctica

La prueba `node tests/practice-start-fixture.test.cjs` reproduce un cuestionario ficticio de 20 preguntas, inicialmente cerrado, con cuatro alternativas por pregunta. Ejecuta un clic sobre un objeto simulado «Comenzar cuestionario», y usa las funciones reales SICCore y SICRecovery del panel para registrar y validar las preguntas. Comprueba rechazo sin autorización, idempotencia y captura incompleta.

No contiene material del curso ni se conecta a Innovacien, YouTube o Groq. No modifica el comportamiento de la extensión instalada, no inicia intentos reales, no marca ni envía respuestas. Es una prueba de lógica con fixture, no una prueba E2E del navegador ni una verificación de selectores Flutter reales.

La captura del usuario del 3 de diciembre confirma versión 0.4.22 instalada y solicitud de TXT de 1288 segmentos con dos saltos largos. El cuestionario real quedó sin iniciar; no se confirmó extracción de sus 20 preguntas.
