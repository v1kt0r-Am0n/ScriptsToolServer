/* ============================================================================
   DIAGNÓSTICO DE SALUD Y MANTENIMIENTO DE BASE DE DATOS (Solo Lectura)
   Ejecutar posicionado en la base de datos a evaluar.
============================================================================ */

-- 1. RESUMEN GENERAL Y CONFIGURACIÓN CRÍTICA
SELECT 
    d.name AS BaseDeDatos,
    d.state_desc AS Estado,
    d.recovery_model_desc AS ModeloRecuperacion,
    d.compatibility_level AS NivelCompatibilidad,
    CASE WHEN d.is_auto_shrink_on = 1 THEN 'ALERTA: Desactivar AUTO_SHRINK' ELSE 'OK' END AS RevisionAutoShrink,
    CASE WHEN d.is_auto_close_on = 1 THEN 'ALERTA: Desactivar AUTO_CLOSE' ELSE 'OK' END AS RevisionAutoClose,
    CASE WHEN d.page_verify_option_desc <> 'CHECKSUM' THEN 'ALERTA: Cambiar PAGE_VERIFY a CHECKSUM' ELSE 'OK' END AS RevisionChecksum,
    (SELECT MAX(backup_finish_date) FROM msdb.dbo.backupset WHERE database_name = d.name AND type = 'D') AS UltimoBackupFull,
    (SELECT MAX(backup_finish_date) FROM msdb.dbo.backupset WHERE database_name = d.name AND type = 'L') AS UltimoBackupLog
FROM sys.databases AS d
WHERE d.database_id = DB_ID();

-- 2. TAMAÑO DE ARCHIVOS Y USO DE ESPACIO (Data vs Log)
SELECT 
    df.name AS NombreLogico,
    df.type_desc AS TipoArchivo,
    CAST(df.size / 128.0 AS DECIMAL(10,2)) AS TamanoTotal_MB,
    CAST(FILEPROPERTY(df.name, 'SpaceUsed') / 128.0 AS DECIMAL(10,2)) AS EspacioUsado_MB,
    CAST((df.size - FILEPROPERTY(df.name, 'SpaceUsed')) / 128.0 AS DECIMAL(10,2)) AS EspacioLibre_MB,
    CASE 
        WHEN df.is_percent_growth = 1 THEN 'ALERTA: Crecimiento en % (' + CAST(df.growth AS VARCHAR) + '%). Cambiar a MB fijos.'
        ELSE 'OK (' + CAST(df.growth / 128 AS VARCHAR) + ' MB)'
    END AS RevisionAutogrowth,
    df.physical_name AS RutaFisica
FROM sys.database_files AS df;

-- 3. FRAGMENTACIÓN DE ÍNDICES (Mantenimiento recomendado)
SELECT TOP 30
    OBJECT_SCHEMA_NAME(ips.object_id) + '.' + OBJECT_NAME(ips.object_id) AS Tabla,
    i.name AS Indice,
    ips.index_type_desc AS TipoIndice,
    ips.page_count AS Paginas,
    CAST(ips.avg_fragmentation_in_percent AS DECIMAL(5,2)) AS Fragmentacion_Pct,
    CASE 
        WHEN ips.avg_fragmentation_in_percent >= 30 THEN 'REBUILD: ALTER INDEX [' + i.name + '] ON [' + OBJECT_SCHEMA_NAME(ips.object_id) + '].[' + OBJECT_NAME(ips.object_id) + '] REBUILD;'
        WHEN ips.avg_fragmentation_in_percent >= 10 THEN 'REORGANIZE: ALTER INDEX [' + i.name + '] ON [' + OBJECT_SCHEMA_NAME(ips.object_id) + '].[' + OBJECT_NAME(ips.object_id) + '] REORGANIZE;'
        ELSE 'OK (No requiere)'
    END AS AccionRecomendada
FROM sys.dm_db_index_physical_stats(DB_ID(), NULL, NULL, NULL, 'LIMITED') AS ips
INNER JOIN sys.indexes AS i 
    ON ips.object_id = i.object_id AND ips.index_id = i.index_id
WHERE ips.page_count >= 1000 -- Ignora tablas pequeñas donde la fragmentación no impacta
  AND ips.avg_fragmentation_in_percent >= 10
  AND i.name IS NOT NULL
ORDER BY ips.avg_fragmentation_in_percent DESC;

-- 4. ESTADÍSTICAS DESACTUALIZADAS (Afecta el plan de ejecución)
SELECT TOP 20
    OBJECT_SCHEMA_NAME(s.object_id) + '.' + OBJECT_NAME(s.object_id) AS Tabla,
    s.name AS Estadistica,
    sp.last_updated AS UltimaActualizacion,
    sp.rows AS FilasTotales,
    sp.modification_counter AS FilasModificadas,
    'UPDATE STATISTICS [' + OBJECT_SCHEMA_NAME(s.object_id) + '].[' + OBJECT_NAME(s.object_id) + '] [' + s.name + '];' AS AccionRecomendada
FROM sys.stats AS s
CROSS APPLY sys.dm_db_stats_properties(s.object_id, s.stats_id) AS sp
INNER JOIN sys.objects AS o ON s.object_id = o.object_id
WHERE o.type = 'U'
  AND sp.modification_counter > 0
  AND (
      sp.last_updated < DATEADD(DAY, -7, GETDATE())
      OR (sp.rows > 0 AND (sp.modification_counter * 100.0 / sp.rows) >= 10)
  )
ORDER BY sp.modification_counter DESC;

-- 5. ÍNDICES FALTANTES SUGERIDOS POR EL MOTOR (Oportunidades de mejora)
SELECT TOP 15
    CAST(migs.avg_user_impact * (migs.user_seeks + migs.user_scans) AS DECIMAL(18,2)) AS PuntuacionImpacto,
    migs.avg_user_impact AS MejoraEstimada_Pct,
    migs.user_seeks AS Busquedas,
    OBJECT_SCHEMA_NAME(mid.object_id) + '.' + OBJECT_NAME(mid.object_id) AS Tabla,
    'CREATE NONCLUSTERED INDEX [IX_' + OBJECT_NAME(mid.object_id) + '_' + REPLACE(REPLACE(REPLACE(ISNULL(mid.equality_columns, mid.inequality_columns), '[', ''), ']', ''), ', ', '_') + '] ON ' + mid.statement 
    + ' (' + ISNULL(mid.equality_columns, '')
    + CASE WHEN mid.equality_columns IS NOT NULL AND mid.inequality_columns IS NOT NULL THEN ',' ELSE '' END
    + ISNULL(mid.inequality_columns, '') + ')'
    + ISNULL(' INCLUDE (' + mid.included_columns + ')', '') + ';' AS ScriptCreacionSugerido
FROM sys.dm_db_missing_index_group_stats AS migs
INNER JOIN sys.dm_db_missing_index_groups AS mig ON migs.group_handle = mig.index_group_handle
INNER JOIN sys.dm_db_missing_index_details AS mid ON mig.index_handle = mid.index_handle
WHERE mid.database_id = DB_ID()
ORDER BY PuntuacionImpacto DESC;