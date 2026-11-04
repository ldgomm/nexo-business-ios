# Registro automático de avances

Autorizado por el usuario el 1 de noviembre de 2026. Cada ejecutor nuevo debe incorporar el registro al finalizar un PASS verificado y crear commits locales separados en Server, Business y Admin. Los repositorios sin cambios no necesitan un commit vacío.

El estado actual está en `31RPG_CURRENT.json`; los registros de cada hito están en `checkpoints/`. Un PASS de un bloque no equivale a la aceptación de todo el literal activo. Los registros históricos de aceptación se conservan.

Los commits contienen fuentes, pruebas, configuración activa y registros de avance del alcance aprobado. El índice de archivos ajenos a ese alcance se conserva. Los identificadores de los tres commits quedan en la evidencia del ejecutor y en su estado local.

Integración: el siguiente ejecutor debe producir su manifiesto de fuentes, validar su evidencia y llamar `CheckpointSet.prepare()` y `CheckpointSet.commit_all()` antes de anunciar el registro de commits. Debe adaptar `verify_proof` a sus comprobaciones concretas y usar los HEAD del último registro como base. Este mecanismo no observa ni ejecuta scripts antiguos por sí solo.
