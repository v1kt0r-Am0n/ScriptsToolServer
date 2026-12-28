WITH PermisosConsolidados AS (
    -- 1. Permisos asignados DIRECTAMENTE al usuario
    SELECT 
        u.principal_id AS UsuarioID,
        u.name AS Usuario,
        u.type_desc AS TipoUsuario,
        'DIRECTO' AS OrigenPermiso,
        '-' AS RolAsociado,
        perm.state_desc AS EstadoPermiso,
        perm.permission_name AS Permiso,
        perm.class_desc AS NivelPermiso,
        CASE perm.class
            WHEN 0 THEN DB_NAME()
            WHEN 1 THEN OBJECT_SCHEMA_NAME(perm.major_id) + '.' + OBJECT_NAME(perm.major_id)
            WHEN 3 THEN SCHEMA_NAME(perm.major_id)
            ELSE 'Otro'
        END AS Recurso,
        ISNULL(col.name, '-') AS Columna
    FROM sys.database_principals AS u
    INNER JOIN sys.database_permissions AS perm 
        ON u.principal_id = perm.grantee_principal_id
    LEFT JOIN sys.columns AS col 
        ON perm.major_id = col.object_id AND perm.minor_id = col.column_id
    WHERE u.type IN ('S', 'U', 'G')
      AND u.name NOT IN ('guest', 'INFORMATION_SCHEMA', 'sys')
      AND perm.permission_name <> 'CONNECT'

    UNION ALL

    -- 2. Permisos HEREDADOS a través de roles (fijos o personalizados)
    SELECT 
        u.principal_id AS UsuarioID,
        u.name AS Usuario,
        u.type_desc AS TipoUsuario,
        'HEREDADO POR ROL' AS OrigenPermiso,
        r.name AS RolAsociado,
        ISNULL(perm.state_desc, 'ROL_FIJO_IMPLICITO') AS EstadoPermiso,
        ISNULL(perm.permission_name, 'Permisos del rol ' + r.name) AS Permiso,
        ISNULL(perm.class_desc, 'DATABASE') AS NivelPermiso,
        CASE perm.class
            WHEN 0 THEN DB_NAME()
            WHEN 1 THEN OBJECT_SCHEMA_NAME(perm.major_id) + '.' + OBJECT_NAME(perm.major_id)
            WHEN 3 THEN SCHEMA_NAME(perm.major_id)
            ELSE DB_NAME()
        END AS Recurso,
        ISNULL(col.name, '-') AS Columna
    FROM sys.database_principals AS u
    INNER JOIN sys.database_role_members AS drm 
        ON u.principal_id = drm.member_principal_id
    INNER JOIN sys.database_principals AS r 
        ON drm.role_principal_id = r.principal_id
    LEFT JOIN sys.database_permissions AS perm 
        ON r.principal_id = perm.grantee_principal_id
    LEFT JOIN sys.columns AS col 
        ON perm.major_id = col.object_id AND perm.minor_id = col.column_id
    WHERE u.type IN ('S', 'U', 'G')
      AND u.name NOT IN ('guest', 'INFORMATION_SCHEMA', 'sys')
)
SELECT 
    Usuario,
    TipoUsuario,
    OrigenPermiso,
    RolAsociado,
    EstadoPermiso,
    Permiso,
    NivelPermiso,
    Recurso,
    Columna
FROM PermisosConsolidados
ORDER BY Usuario, OrigenPermiso, RolAsociado, NivelPermiso, Recurso;