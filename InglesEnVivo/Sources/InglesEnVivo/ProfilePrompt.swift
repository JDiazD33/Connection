import Foundation

enum ProfilePrompt {
    static func instructions(notes: String) -> String {
        let context = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        return """
        Crea mi archivo perfil.md para Connection. Lo usaré para practicar y responder en inglés en una entrevista. Mis apuntes para esta entrevista son los siguientes.
        \(context.isEmpty ? "(Aún no especifiqué la entrevista.)" : context)

        Antes de escribirlo, usa solo hechos que te haya confirmado. Si falta información esencial, hazme en un solo mensaje hasta seis preguntas concretas. Pregunta por la oportunidad real (beca, intercambio o empleo), el país, la institución o empresa, mi motivación, un logro con mi aporte y mi nivel de inglés. No asumas el destino ni mezcles convocatorias. No inventes experiencia, cifras, idiomas o detalles familiares. Omite datos sensibles y marca lo desconocido como Por completar.

        Después entrégame únicamente un Markdown en UTF-8, sin tablas, comentarios ni bloques de código. Usa unas 500 a 850 palabras en total, con una idea verificable por línea. Evita repetir hechos. Usa estos encabezados y sustituye las indicaciones por mis datos.

        # Perfil
        ## Contexto de la entrevista
        Copia mis apuntes literalmente si los di. Añade el puesto o beca, país, institución y el motivo concreto que me conecta con esa oportunidad.
        ## Datos básicos
        Nombre, ciudad y país de origen, ocupación, idiomas y nivel real de inglés.
        ## Estudios
        Carrera, etapa, cursos relevantes y qué quiero aprender.
        ## Trabajo y proyectos
        Dos ejemplos distintos. En cada uno indica el problema, qué hice personalmente, las herramientas, el resultado y qué aprendí.
        ## Trabajo en equipo
        Un desacuerdo real, cómo lo resolví y qué haría distinto.
        ## Familia y amigos
        Cómo nos relacionamos y un ejemplo que me sienta cómodo compartiendo.
        ## Intereses y tiempo libre
        Actividades, pasatiempos, frecuencia y por qué me gustan.
        ## Personalidad
        Una fortaleza y un aspecto que estoy mejorando, con ejemplos.
        ## Motivación y metas
        Para una beca, por qué ese programa y país, qué aportaría y cómo aplicaría lo aprendido al volver. Para un trabajo, por qué ese puesto, qué problema puedo resolver y cómo contribuiría al equipo.
        ## Respuestas preparadas

        Bajo ese último encabezado prepara de 8 a 12 preguntas probables, solo cuando existan datos para responder. Incluye presentación, estudios, familia, hobbies, motivación, un proyecto, un reto, una pregunta difícil de dos partes y otra para el entrevistador. Cada bloque debe tener exactamente tres líneas con este formato, sin etiquetas adicionales.

        ### Tell me about yourself.
        ES: Cuéntame sobre ti.
        EN: [Sustituye esto por mi respuesta en inglés.]

        ES traduce la pregunta. EN es la respuesta que diría en primera persona, natural y fluida a mi nivel de inglés. Empieza por la idea principal. Usa 1 o 2 frases para datos sencillos, 35 a 60 palabras para ejemplos y hasta 80 para una pregunta compleja. Responde todas sus partes con una acción y un resultado concretos. Varía los ejemplos. Evita frases de relleno, elogios genéricos y plantillas sin completar.
        """
    }
}
