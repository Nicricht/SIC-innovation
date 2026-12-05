# Diagnóstico real de montaje

La prueba de consola en Innovacien, contexto superior, detectó un shadow root abierto en flt-glass-pane y 10 elementos Flutter. No detectó iframe, video ni marco hijo antes de reproducir. Al cuarto segundo de observación tras iniciar reproducción apareció un iframe sin hostname expuesto por su atributo src, y un marco hijo; no apareció video HTML5 en los roots abiertos. Performance registró img.youtube.com antes y después. Próximo paso: clasificar miniaturas por identificador anónimo y procedencia, sin almacenar IDs ni contenido. Un recurso histórico por sí solo no demuestra identidad de la clase actual.

La prueba de miniatura confirmó un candidato único, una entrada maxresdefault.jpg y un marco hijo. Falta corroborar la identidad mediante el reproductor actual o una miniatura visible vinculada. Se añade inspección de documentos hijos accesibles por el navegador, sin cruzar restricciones de origen ni recopilar IDs.

La prueba de identidad detectó un iframe srcdoc accesible y un iframe interno inaccesible; no obtuvo identificadores del reproductor ni coincidencia con la miniatura. Se conserva el criterio de no aceptar un candidato histórico como identidad confirmada. Próximo diagnóstico: clasificar el origen del marco y comparar huellas locales de los enlaces públicos del reproductor en su propio contexto DevTools. No registrar las huellas ni los IDs en GitHub.

Prueba real en contexto DevTools del iframe youtube-nocookie: un elemento video, cero enlaces de título y cero miniaturas del reproductor. Se añade diagnóstico de solo lectura de métodos expuestos por el elemento del reproductor, sin almacenar IDs. Pendiente validar disponibilidad y consistencia.

Resultado real positivo: en contexto youtube-nocookie /embed/, el elemento reproductor existe y getVideoUrl/getVideoData devolvieron identificadores válidos coincidentes. Se implementa puente MAIN/aislado limitado a la identidad del video, sin guardar identificadores reales. La prueba en consola no certifica aún la extensión instalada.

Prueba real en YouTube: el control Mostrar transcripción fue encontrado y el DOM expuso 1288 segmentos en 2,89 s, con 142819 caracteres de innerText y cero descargas solicitadas por el script. Es un conteo bruto, no una prueba de cobertura. Siguiente prueba: ejecutar los mismos selectores y validación de extremos del extractor de producción; copiar únicamente métricas, sin texto de clase ni identificadores.

Prueba de cobertura real: tras un intento con panel sin filas, la segunda lectura encontró 1288 segmentos únicos, cero omitidos y duplicados, 95724 caracteres, extremos 0 y 12910 s frente a 12918 s de duración, 2 saltos largos (máximo 1211 s), extracción 28 ms. Cumple validación de extremos, no implica cobertura sin huecos. Próxima prueba: escribir y recuperar un registro sintético equivalente en chrome.storage.local desde el mundo aislado de SIC, eliminar solo la clave diagnóstica y copiar métricas.

Prueba real chrome.storage.local desde el mundo aislado SIC: escritura y lectura de 1288 registros sintéticos, integridad confirmada, 134181 bytes, 33 ms y eliminación de la clave temporal confirmada. Sin contenido real ni descargas. Se añade confirmación de lectura al guardado de producción y se elimina el botón flotante de YouTube, manteniendo exportación explícita desde la biblioteca.
