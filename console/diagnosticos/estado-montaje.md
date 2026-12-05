# Diagnóstico real de montaje

La prueba de consola en Innovacien, contexto superior, detectó un shadow root abierto en flt-glass-pane y 10 elementos Flutter. No detectó iframe, video ni marco hijo antes de reproducir. Al cuarto segundo de observación tras iniciar reproducción apareció un iframe sin hostname expuesto por su atributo src, y un marco hijo; no apareció video HTML5 en los roots abiertos. Performance registró img.youtube.com antes y después. Próximo paso: clasificar miniaturas por identificador anónimo y procedencia, sin almacenar IDs ni contenido. Un recurso histórico por sí solo no demuestra identidad de la clase actual.

La prueba de miniatura confirmó un candidato único, una entrada maxresdefault.jpg y un marco hijo. Falta corroborar la identidad mediante el reproductor actual o una miniatura visible vinculada. Se añade inspección de documentos hijos accesibles por el navegador, sin cruzar restricciones de origen ni recopilar IDs.
