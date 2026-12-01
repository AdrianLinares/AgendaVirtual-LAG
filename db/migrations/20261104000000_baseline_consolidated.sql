-- migrate:up
-- Baseline consolidado: supabase-schema.sql + 29 migraciones de agenda-virtual-liceo
-- + fixes de compatibilidad Fase 0.2 (handle_new_user search_path, RLS recursion join tables).
-- Fuente schema: sha256 0561b80a4e9b314bed8c513d387fdb89c6bea385eb57d996cb3d009d92007162
-- Fuente commit: a2d109c1fa173515893aa091d7061d8a0e32992e (agenda-virtual-liceo)
-- Generado por consolidación reproducible sobre supabase/postgres:15.19.0.018 + supabase/gotrue:v2.195.0.
-- Requiere: schema auth y roles de Supabase ya presentes (imagen supabase/postgres + GoTrue migrado).

--
-- PostgreSQL database dump
--


-- Dumped from database version 15.19
-- Dumped by pg_dump version 15.19

SET statement_timeout = 0;
SET lock_timeout = 0;
SET idle_in_transaction_session_timeout = 0;
SET client_encoding = 'UTF8';
SET standard_conforming_strings = on;
SELECT pg_catalog.set_config('search_path', '', false);
SET check_function_bodies = false;
SET xmloption = content;
SET client_min_messages = warning;
SET row_security = off;

--
-- Name: public; Type: SCHEMA; Schema: -; Owner: -
--

CREATE SCHEMA IF NOT EXISTS public;


--
-- Name: SCHEMA public; Type: COMMENT; Schema: -; Owner: -
--

COMMENT ON SCHEMA public IS 'standard public schema';


--
-- Name: asistencia_estado; Type: TYPE; Schema: public; Owner: -
--

CREATE TYPE public.asistencia_estado AS ENUM (
    'presente',
    'ausente',
    'tarde',
    'excusa'
);


--
-- Name: mensaje_estado; Type: TYPE; Schema: public; Owner: -
--

CREATE TYPE public.mensaje_estado AS ENUM (
    'enviado',
    'leido',
    'archivado'
);


--
-- Name: permiso_estado; Type: TYPE; Schema: public; Owner: -
--

CREATE TYPE public.permiso_estado AS ENUM (
    'pendiente',
    'aprobado',
    'rechazado'
);


--
-- Name: user_role; Type: TYPE; Schema: public; Owner: -
--

CREATE TYPE public.user_role AS ENUM (
    'administrador',
    'administrativo',
    'docente',
    'estudiante',
    'padre'
);


--
-- Name: enqueue_email_notification_for_message(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.enqueue_email_notification_for_message() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
DECLARE
    v_enabled BOOLEAN;
    v_destinatario_email TEXT;
    v_destinatario_nombre TEXT;
    v_remitente_email TEXT;
    v_remitente_nombre TEXT;
BEGIN
    v_enabled := public.is_feature_enabled('mensajes_email_notificaciones');

    -- Infraestructura "apagada" por defecto
    IF NOT v_enabled THEN
        RETURN NEW;
    END IF;

    SELECT p.email, p.nombre_completo
      INTO v_destinatario_email, v_destinatario_nombre
    FROM public.profiles p
    WHERE p.id = NEW.destinatario_id
      AND p.activo = true
    LIMIT 1;

    IF v_destinatario_email IS NULL THEN
        RETURN NEW;
    END IF;

    SELECT p.email, p.nombre_completo
      INTO v_remitente_email, v_remitente_nombre
    FROM public.profiles p
    WHERE p.id = NEW.remitente_id
    LIMIT 1;

    INSERT INTO public.email_notifications_queue (
        mensaje_id,
        remitente_id,
        destinatario_id,
        destinatario_email,
        destinatario_nombre,
        remitente_email,
        remitente_nombre,
        asunto,
        contenido_preview,
        status,
        next_retry_at
    )
    VALUES (
        NEW.id,
        NEW.remitente_id,
        NEW.destinatario_id,
        lower(trim(v_destinatario_email)),
        v_destinatario_nombre,
        CASE WHEN v_remitente_email IS NULL THEN NULL ELSE lower(trim(v_remitente_email)) END,
        v_remitente_nombre,
        NEW.asunto,
        left(NEW.contenido, 240),
        'pending',
        NOW()
    )
    ON CONFLICT (mensaje_id) DO NOTHING;

    RETURN NEW;
END;
$$;


--
-- Name: get_user_role(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.get_user_role() RETURNS public.user_role
    LANGUAGE sql SECURITY DEFINER
    SET search_path TO 'public'
    SET row_security TO 'off'
    AS $$
    SELECT rol FROM public.profiles WHERE id = auth.uid();
$$;


--
-- Name: handle_new_user(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.handle_new_user() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
BEGIN
    INSERT INTO public.profiles (id, email, nombre_completo, rol)
    VALUES (
        NEW.id,
        NEW.email,
        COALESCE(NEW.raw_user_meta_data->>'nombre_completo', NEW.email),
        COALESCE((NEW.raw_user_meta_data->>'rol')::user_role, 'estudiante')
    );
    RETURN NEW;
END;
$$;


--
-- Name: is_admin(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.is_admin() RETURNS boolean
    LANGUAGE sql SECURITY DEFINER
    SET search_path TO 'public'
    SET row_security TO 'off'
    AS $$
    SELECT COALESCE(public.get_user_role() = 'administrador', false);
$$;


--
-- Name: is_docente(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.is_docente() RETURNS boolean
    LANGUAGE sql SECURITY DEFINER
    SET search_path TO 'public'
    SET row_security TO 'off'
    AS $$
    SELECT COALESCE(public.get_user_role() = 'docente', false);
$$;


--
-- Name: is_feature_enabled(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.is_feature_enabled(flag_key text) RETURNS boolean
    LANGUAGE sql STABLE
    SET search_path TO 'public'
    AS $$
    SELECT COALESCE((
        SELECT enabled
        FROM public.feature_flags
        WHERE key = flag_key
        LIMIT 1
    ), false);
$$;


--
-- Name: notas_count(json); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.notas_count(params json DEFAULT NULL::json) RETURNS bigint
    LANGUAGE plpgsql
    AS $$
DECLARE
    result_count bigint;
    periodo_filter text[];
    grupo_filter text[];
    asignatura_filter text[];
    estudiante_filter text;
    search_filter text;
BEGIN
    -- Extract filters from params JSON
    periodo_filter := ARRAY(SELECT json_array_elements_text(params->'periodo_id'))::text[];
    grupo_filter := CASE WHEN params ? 'grupo_id' THEN ARRAY(SELECT json_array_elements_text(params->'grupo_id'))::text[] ELSE NULL END;
    asignatura_filter := CASE WHEN params ? 'asignatura_id' THEN ARRAY(SELECT json_array_elements_text(params->'asignatura_id'))::text[] ELSE NULL END;
    estudiante_filter := params->>'estudiante_id';
    search_filter := params->>'search';

    -- Build the query dynamically
    EXECUTE format(
        'SELECT COUNT(*) FROM public.notas n
         JOIN public.asignaturas a ON n.asignatura_id = a.id
         JOIN public.periodos p ON n.periodo_id = p.id
         JOIN public.grupos g ON n.grupo_id = g.id
         JOIN public.profiles pr ON n.estudiante_id = pr.id
         WHERE (%L IS NULL OR n.periodo_id = ANY(%L))
           AND (%L IS NULL OR n.grupo_id = ANY(%L))
           AND (%L IS NULL OR n.asignatura_id = ANY(%L))
           AND (%L IS NULL OR n.estudiante_id = %L)
           AND (%L IS NULL OR (a.nombre ILIKE %L OR pr.nombre_completo ILIKE %L))',
        periodo_filter, periodo_filter,
        grupo_filter, grupo_filter,
        asignatura_filter, asignatura_filter,
        estudiante_filter, estudiante_filter,
        search_filter, '%' || search_filter || '%', '%' || search_filter || '%'
    ) INTO result_count;

    RETURN result_count;
END;
$$;


--
-- Name: recalculate_boletin_from_notas(uuid, uuid, uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.recalculate_boletin_from_notas(p_estudiante_id uuid, p_periodo_id uuid, p_grupo_id uuid DEFAULT NULL::uuid) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
DECLARE
  v_promedio NUMERIC;
  v_total INTEGER;
  v_grupo_id UUID;
BEGIN
  SELECT COUNT(*)::INTEGER, AVG(n.nota)
  INTO v_total, v_promedio
  FROM public.notas n
  WHERE n.estudiante_id = p_estudiante_id
    AND n.periodo_id = p_periodo_id;

  IF v_total = 0 THEN
    DELETE FROM public.boletines b
    WHERE b.estudiante_id = p_estudiante_id
      AND b.periodo_id = p_periodo_id;
    RETURN;
  END IF;

  v_grupo_id := COALESCE(
    p_grupo_id,
    (
      SELECT n.grupo_id
      FROM public.notas n
      WHERE n.estudiante_id = p_estudiante_id
        AND n.periodo_id = p_periodo_id
      ORDER BY n.created_at DESC
      LIMIT 1
    )
  );

  INSERT INTO public.boletines (
    estudiante_id,
    periodo_id,
    grupo_id,
    promedio_general,
    fecha_generacion,
    generado_por
  )
  VALUES (
    p_estudiante_id,
    p_periodo_id,
    v_grupo_id,
    ROUND(v_promedio::NUMERIC, 2),
    NOW(),
    auth.uid()
  )
  ON CONFLICT (estudiante_id, periodo_id)
  DO UPDATE
    SET grupo_id = EXCLUDED.grupo_id,
        promedio_general = EXCLUDED.promedio_general,
        fecha_generacion = NOW(),
        generado_por = COALESCE(public.boletines.generado_por, EXCLUDED.generado_por);
END;
$$;


--
-- Name: set_email_queue_updated_at(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.set_email_queue_updated_at() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO 'public'
    AS $$
BEGIN
    NEW.updated_at := NOW();
    RETURN NEW;
END;
$$;


--
-- Name: sync_boletines_from_notas_trigger(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.sync_boletines_from_notas_trigger() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
BEGIN
  IF TG_OP = 'INSERT' THEN
    PERFORM public.recalculate_boletin_from_notas(NEW.estudiante_id, NEW.periodo_id, NEW.grupo_id);
    RETURN NEW;
  END IF;

  IF TG_OP = 'UPDATE' THEN
    IF OLD.estudiante_id IS DISTINCT FROM NEW.estudiante_id
      OR OLD.periodo_id IS DISTINCT FROM NEW.periodo_id THEN
      PERFORM public.recalculate_boletin_from_notas(OLD.estudiante_id, OLD.periodo_id, OLD.grupo_id);
    END IF;

    PERFORM public.recalculate_boletin_from_notas(NEW.estudiante_id, NEW.periodo_id, NEW.grupo_id);
    RETURN NEW;
  END IF;

  -- DELETE
  PERFORM public.recalculate_boletin_from_notas(OLD.estudiante_id, OLD.periodo_id, OLD.grupo_id);
  RETURN OLD;
END;
$$;


--
-- Name: teacher_has_student_in_assigned_group(uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.teacher_has_student_in_assigned_group(p_student_id uuid) RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
    SELECT EXISTS (
        SELECT 1
        FROM public.estudiantes_grupos eg
        JOIN public.asignaciones_docentes ad
          ON ad.grupo_id = eg.grupo_id
        WHERE ad.docente_id = auth.uid()
          AND eg.estudiante_id = p_student_id
          AND eg.estado = 'activo'
    );
$$;


--
-- Name: FUNCTION teacher_has_student_in_assigned_group(p_student_id uuid); Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON FUNCTION public.teacher_has_student_in_assigned_group(p_student_id uuid) IS 'Helper anti-recursión RLS: valida si el docente autenticado tiene asignado al estudiante en algún grupo activo.';


--
-- Name: update_updated_at_column(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.update_updated_at_column() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO 'public'
    AS $$
BEGIN
    NEW.updated_at = NOW();
    RETURN NEW;
END;
$$;


SET default_tablespace = '';

SET default_table_access_method = heap;

--
-- Name: anuncios; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.anuncios (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    titulo text NOT NULL,
    contenido text NOT NULL,
    autor_id uuid,
    destinatarios text[],
    grupo_id uuid,
    importante boolean DEFAULT false,
    fecha_publicacion timestamp with time zone DEFAULT now(),
    fecha_expiracion timestamp with time zone,
    drive_public_urls text[],
    created_at timestamp with time zone DEFAULT now()
);


--
-- Name: asignaciones_docentes; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.asignaciones_docentes (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    docente_id uuid,
    grupo_id uuid,
    asignatura_id uuid,
    "año_academico" integer NOT NULL,
    created_at timestamp with time zone DEFAULT now()
);


--
-- Name: asignaturas; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.asignaturas (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    nombre text NOT NULL,
    codigo text,
    descripcion text,
    created_at timestamp with time zone DEFAULT now()
);


--
-- Name: asistencias; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.asistencias (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    estudiante_id uuid,
    grupo_id uuid,
    fecha date NOT NULL,
    estado public.asistencia_estado NOT NULL,
    asignatura_id uuid,
    observaciones text,
    registrado_por uuid,
    created_at timestamp with time zone DEFAULT now()
);


--
-- Name: boletines; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.boletines (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    estudiante_id uuid,
    periodo_id uuid,
    grupo_id uuid,
    promedio_general numeric(5,2),
    observaciones_generales text,
    observaciones_director text,
    fecha_generacion timestamp with time zone DEFAULT now(),
    generado_por uuid,
    created_at timestamp with time zone DEFAULT now(),
    CONSTRAINT boletines_promedio_general_check CHECK (((promedio_general IS NULL) OR ((promedio_general >= (10)::numeric) AND (promedio_general <= (100)::numeric))))
);


--
-- Name: citaciones; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.citaciones (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    estudiante_id uuid,
    citado text NOT NULL,
    motivo text NOT NULL,
    descripcion text,
    fecha_citacion timestamp with time zone NOT NULL,
    lugar text,
    creado_por uuid,
    asistio boolean,
    observaciones text,
    created_at timestamp with time zone DEFAULT now()
);


--
-- Name: email_notifications_queue; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.email_notifications_queue (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    mensaje_id uuid NOT NULL,
    remitente_id uuid NOT NULL,
    destinatario_id uuid NOT NULL,
    destinatario_email text NOT NULL,
    destinatario_nombre text,
    asunto text NOT NULL,
    contenido_preview text,
    status text DEFAULT 'pending'::text NOT NULL,
    attempts integer DEFAULT 0 NOT NULL,
    next_retry_at timestamp with time zone,
    sent_at timestamp with time zone,
    last_error text,
    provider_message_id text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    remitente_nombre text,
    remitente_email text,
    CONSTRAINT email_notifications_queue_status_check CHECK ((status = ANY (ARRAY['pending'::text, 'processing'::text, 'sent'::text, 'failed'::text, 'cancelled'::text])))
);


--
-- Name: estudiantes_grupos; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.estudiantes_grupos (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    estudiante_id uuid,
    grupo_id uuid,
    "año_academico" integer NOT NULL,
    estado text DEFAULT 'activo'::text,
    created_at timestamp with time zone DEFAULT now()
);


--
-- Name: eventos; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.eventos (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    titulo text NOT NULL,
    descripcion text,
    tipo text NOT NULL,
    fecha_inicio timestamp with time zone NOT NULL,
    fecha_fin timestamp with time zone,
    todo_el_dia boolean DEFAULT false,
    lugar text,
    destinatarios text[],
    grupo_id uuid,
    drive_public_urls text[],
    creado_por uuid,
    created_at timestamp with time zone DEFAULT now()
);


--
-- Name: feature_flags; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.feature_flags (
    key text NOT NULL,
    enabled boolean DEFAULT false NOT NULL,
    description text,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);


--
-- Name: grados; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.grados (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    nombre text NOT NULL,
    nivel text NOT NULL,
    created_at timestamp with time zone DEFAULT now()
);


--
-- Name: grupos; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.grupos (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    grado_id uuid,
    nombre text NOT NULL,
    "año_academico" integer NOT NULL,
    director_grupo_id uuid,
    created_at timestamp with time zone DEFAULT now()
);


--
-- Name: horarios; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.horarios (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    grupo_id uuid,
    asignatura_id uuid,
    docente_id uuid,
    dia_semana integer NOT NULL,
    hora_inicio time without time zone NOT NULL,
    hora_fin time without time zone NOT NULL,
    aula text,
    "año_academico" integer NOT NULL,
    created_at timestamp with time zone DEFAULT now(),
    CONSTRAINT horarios_dia_semana_check CHECK (((dia_semana >= 1) AND (dia_semana <= 5)))
);


--
-- Name: mensajes; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.mensajes (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    remitente_id uuid,
    destinatario_id uuid,
    asunto text NOT NULL,
    contenido text NOT NULL,
    firma text,
    estado public.mensaje_estado DEFAULT 'enviado'::public.mensaje_estado,
    leido_en timestamp with time zone,
    created_at timestamp with time zone DEFAULT now()
);


--
-- Name: COLUMN mensajes.firma; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.mensajes.firma IS 'Snapshot de la firma institucional del remitente al enviar. NULL para roles sin firma.';


--
-- Name: notas; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.notas (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    estudiante_id uuid,
    asignatura_id uuid,
    periodo_id uuid,
    grupo_id uuid,
    docente_id uuid,
    nota numeric(5,2) NOT NULL,
    observaciones text,
    created_at timestamp with time zone DEFAULT now(),
    updated_at timestamp with time zone DEFAULT now(),
    CONSTRAINT notas_nota_check CHECK (((nota >= (10)::numeric) AND (nota <= (100)::numeric)))
);


--
-- Name: padres_estudiantes; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.padres_estudiantes (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    padre_id uuid,
    estudiante_id uuid,
    parentesco text NOT NULL,
    principal boolean DEFAULT false,
    created_at timestamp with time zone DEFAULT now()
);


--
-- Name: periodos; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.periodos (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    nombre text NOT NULL,
    numero integer NOT NULL,
    "año_academico" integer NOT NULL,
    fecha_inicio date NOT NULL,
    fecha_fin date NOT NULL,
    created_at timestamp with time zone DEFAULT now()
);


--
-- Name: permisos; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.permisos (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    estudiante_id uuid,
    tipo text NOT NULL,
    fecha_inicio date NOT NULL,
    fecha_fin date NOT NULL,
    motivo text NOT NULL,
    descripcion text,
    soporte_url text,
    estado public.permiso_estado DEFAULT 'pendiente'::public.permiso_estado,
    solicitado_por uuid,
    revisado_por uuid,
    fecha_revision timestamp with time zone,
    observaciones_revision text,
    created_at timestamp with time zone DEFAULT now()
);


--
-- Name: profiles; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.profiles (
    id uuid NOT NULL,
    email text NOT NULL,
    nombre_completo text NOT NULL,
    rol public.user_role NOT NULL,
    titulo_profesional text,
    telefono text,
    direccion text,
    foto_url text,
    activo boolean DEFAULT true,
    created_at timestamp with time zone DEFAULT now(),
    updated_at timestamp with time zone DEFAULT now()
);


--
-- Name: COLUMN profiles.titulo_profesional; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.profiles.titulo_profesional IS 'Titulo profesional del docente o administrativo. Se usa para componer la firma de los mensajes internos.';


--
-- Name: seguimientos; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.seguimientos (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    estudiante_id uuid,
    tipo text NOT NULL,
    titulo text NOT NULL,
    descripcion text NOT NULL,
    fecha_registro date DEFAULT CURRENT_DATE NOT NULL,
    registrado_por uuid,
    acciones_tomadas text,
    requiere_seguimiento boolean DEFAULT false,
    fecha_seguimiento date,
    created_at timestamp with time zone DEFAULT now()
);


--
-- Name: anuncios anuncios_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.anuncios
    ADD CONSTRAINT anuncios_pkey PRIMARY KEY (id);


--
-- Name: asignaciones_docentes asignaciones_docentes_docente_id_grupo_id_asignatura_id_añ_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.asignaciones_docentes
    ADD CONSTRAINT "asignaciones_docentes_docente_id_grupo_id_asignatura_id_añ_key" UNIQUE (docente_id, grupo_id, asignatura_id, "año_academico");


--
-- Name: asignaciones_docentes asignaciones_docentes_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.asignaciones_docentes
    ADD CONSTRAINT asignaciones_docentes_pkey PRIMARY KEY (id);


--
-- Name: asignaturas asignaturas_codigo_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.asignaturas
    ADD CONSTRAINT asignaturas_codigo_key UNIQUE (codigo);


--
-- Name: asignaturas asignaturas_nombre_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.asignaturas
    ADD CONSTRAINT asignaturas_nombre_key UNIQUE (nombre);


--
-- Name: asignaturas asignaturas_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.asignaturas
    ADD CONSTRAINT asignaturas_pkey PRIMARY KEY (id);


--
-- Name: asistencias asistencias_estudiante_id_fecha_asignatura_id_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.asistencias
    ADD CONSTRAINT asistencias_estudiante_id_fecha_asignatura_id_key UNIQUE (estudiante_id, fecha, asignatura_id);


--
-- Name: asistencias asistencias_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.asistencias
    ADD CONSTRAINT asistencias_pkey PRIMARY KEY (id);


--
-- Name: boletines boletines_estudiante_id_periodo_id_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.boletines
    ADD CONSTRAINT boletines_estudiante_id_periodo_id_key UNIQUE (estudiante_id, periodo_id);


--
-- Name: boletines boletines_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.boletines
    ADD CONSTRAINT boletines_pkey PRIMARY KEY (id);


--
-- Name: citaciones citaciones_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.citaciones
    ADD CONSTRAINT citaciones_pkey PRIMARY KEY (id);


--
-- Name: email_notifications_queue email_notifications_queue_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.email_notifications_queue
    ADD CONSTRAINT email_notifications_queue_pkey PRIMARY KEY (id);


--
-- Name: email_notifications_queue email_notifications_queue_unique_message; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.email_notifications_queue
    ADD CONSTRAINT email_notifications_queue_unique_message UNIQUE (mensaje_id);


--
-- Name: estudiantes_grupos estudiantes_grupos_estudiante_id_año_academico_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.estudiantes_grupos
    ADD CONSTRAINT "estudiantes_grupos_estudiante_id_año_academico_key" UNIQUE (estudiante_id, "año_academico");


--
-- Name: estudiantes_grupos estudiantes_grupos_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.estudiantes_grupos
    ADD CONSTRAINT estudiantes_grupos_pkey PRIMARY KEY (id);


--
-- Name: eventos eventos_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.eventos
    ADD CONSTRAINT eventos_pkey PRIMARY KEY (id);


--
-- Name: feature_flags feature_flags_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.feature_flags
    ADD CONSTRAINT feature_flags_pkey PRIMARY KEY (key);


--
-- Name: grados grados_nombre_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.grados
    ADD CONSTRAINT grados_nombre_key UNIQUE (nombre);


--
-- Name: grados grados_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.grados
    ADD CONSTRAINT grados_pkey PRIMARY KEY (id);


--
-- Name: grupos grupos_grado_id_nombre_año_academico_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.grupos
    ADD CONSTRAINT "grupos_grado_id_nombre_año_academico_key" UNIQUE (grado_id, nombre, "año_academico");


--
-- Name: grupos grupos_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.grupos
    ADD CONSTRAINT grupos_pkey PRIMARY KEY (id);


--
-- Name: horarios horarios_grupo_id_dia_semana_hora_inicio_año_academico_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.horarios
    ADD CONSTRAINT "horarios_grupo_id_dia_semana_hora_inicio_año_academico_key" UNIQUE (grupo_id, dia_semana, hora_inicio, "año_academico");


--
-- Name: horarios horarios_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.horarios
    ADD CONSTRAINT horarios_pkey PRIMARY KEY (id);


--
-- Name: mensajes mensajes_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.mensajes
    ADD CONSTRAINT mensajes_pkey PRIMARY KEY (id);


--
-- Name: notas notas_estudiante_id_asignatura_id_periodo_id_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.notas
    ADD CONSTRAINT notas_estudiante_id_asignatura_id_periodo_id_key UNIQUE (estudiante_id, asignatura_id, periodo_id);


--
-- Name: notas notas_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.notas
    ADD CONSTRAINT notas_pkey PRIMARY KEY (id);


--
-- Name: padres_estudiantes padres_estudiantes_padre_id_estudiante_id_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.padres_estudiantes
    ADD CONSTRAINT padres_estudiantes_padre_id_estudiante_id_key UNIQUE (padre_id, estudiante_id);


--
-- Name: padres_estudiantes padres_estudiantes_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.padres_estudiantes
    ADD CONSTRAINT padres_estudiantes_pkey PRIMARY KEY (id);


--
-- Name: periodos periodos_numero_año_academico_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.periodos
    ADD CONSTRAINT "periodos_numero_año_academico_key" UNIQUE (numero, "año_academico");


--
-- Name: periodos periodos_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.periodos
    ADD CONSTRAINT periodos_pkey PRIMARY KEY (id);


--
-- Name: permisos permisos_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.permisos
    ADD CONSTRAINT permisos_pkey PRIMARY KEY (id);


--
-- Name: profiles profiles_email_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.profiles
    ADD CONSTRAINT profiles_email_key UNIQUE (email);


--
-- Name: profiles profiles_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.profiles
    ADD CONSTRAINT profiles_pkey PRIMARY KEY (id);


--
-- Name: seguimientos seguimientos_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.seguimientos
    ADD CONSTRAINT seguimientos_pkey PRIMARY KEY (id);


--
-- Name: idx_anuncios_destinatarios_gin; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_anuncios_destinatarios_gin ON public.anuncios USING gin (destinatarios);


--
-- Name: idx_anuncios_fecha; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_anuncios_fecha ON public.anuncios USING btree (fecha_publicacion);


--
-- Name: idx_asignaciones_docentes_docente_grupo; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_asignaciones_docentes_docente_grupo ON public.asignaciones_docentes USING btree (docente_id, grupo_id);


--
-- Name: idx_asistencias_estudiante; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_asistencias_estudiante ON public.asistencias USING btree (estudiante_id);


--
-- Name: idx_asistencias_fecha; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_asistencias_fecha ON public.asistencias USING btree (fecha);


--
-- Name: idx_citaciones_estudiante_fecha; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_citaciones_estudiante_fecha ON public.citaciones USING btree (estudiante_id, fecha_citacion DESC);


--
-- Name: idx_email_queue_destinatario; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_email_queue_destinatario ON public.email_notifications_queue USING btree (destinatario_id, created_at DESC);


--
-- Name: idx_email_queue_status_retry; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_email_queue_status_retry ON public.email_notifications_queue USING btree (status, next_retry_at, created_at);


--
-- Name: idx_estudiantes_grupos_estudiante; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_estudiantes_grupos_estudiante ON public.estudiantes_grupos USING btree (estudiante_id);


--
-- Name: idx_estudiantes_grupos_grupo; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_estudiantes_grupos_grupo ON public.estudiantes_grupos USING btree (grupo_id);


--
-- Name: idx_estudiantes_grupos_grupo_estudiante_estado; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_estudiantes_grupos_grupo_estudiante_estado ON public.estudiantes_grupos USING btree (grupo_id, estudiante_id, estado);


--
-- Name: idx_eventos_destinatarios_gin; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_eventos_destinatarios_gin ON public.eventos USING gin (destinatarios);


--
-- Name: idx_eventos_fecha; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_eventos_fecha ON public.eventos USING btree (fecha_inicio);


--
-- Name: idx_mensajes_destinatario; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_mensajes_destinatario ON public.mensajes USING btree (destinatario_id);


--
-- Name: idx_mensajes_destinatario_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_mensajes_destinatario_created_at ON public.mensajes USING btree (destinatario_id, created_at DESC);


--
-- Name: idx_mensajes_destinatario_estado; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_mensajes_destinatario_estado ON public.mensajes USING btree (destinatario_id, estado);


--
-- Name: idx_mensajes_remitente; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_mensajes_remitente ON public.mensajes USING btree (remitente_id);


--
-- Name: idx_mensajes_remitente_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_mensajes_remitente_created_at ON public.mensajes USING btree (remitente_id, created_at DESC);


--
-- Name: idx_notas_estudiante; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_notas_estudiante ON public.notas USING btree (estudiante_id);


--
-- Name: idx_notas_periodo; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_notas_periodo ON public.notas USING btree (periodo_id);


--
-- Name: idx_notas_unique_estudiante_asignatura_periodo; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX idx_notas_unique_estudiante_asignatura_periodo ON public.notas USING btree (estudiante_id, asignatura_id, periodo_id);


--
-- Name: idx_padres_estudiantes_estudiante; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_padres_estudiantes_estudiante ON public.padres_estudiantes USING btree (estudiante_id);


--
-- Name: idx_padres_estudiantes_padre; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_padres_estudiantes_padre ON public.padres_estudiantes USING btree (padre_id);


--
-- Name: idx_permisos_estudiante_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_permisos_estudiante_created_at ON public.permisos USING btree (estudiante_id, created_at DESC);


--
-- Name: idx_profiles_activo; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_profiles_activo ON public.profiles USING btree (activo);


--
-- Name: idx_profiles_rol; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_profiles_rol ON public.profiles USING btree (rol);


--
-- Name: idx_profiles_role_active_name; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_profiles_role_active_name ON public.profiles USING btree (rol, activo, nombre_completo);


--
-- Name: mensajes trg_enqueue_email_notification_for_message; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER trg_enqueue_email_notification_for_message AFTER INSERT ON public.mensajes FOR EACH ROW EXECUTE FUNCTION public.enqueue_email_notification_for_message();


--
-- Name: email_notifications_queue trg_set_email_queue_updated_at; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER trg_set_email_queue_updated_at BEFORE UPDATE ON public.email_notifications_queue FOR EACH ROW EXECUTE FUNCTION public.set_email_queue_updated_at();


--
-- Name: notas trg_sync_boletines_from_notas; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER trg_sync_boletines_from_notas AFTER INSERT OR DELETE OR UPDATE ON public.notas FOR EACH ROW EXECUTE FUNCTION public.sync_boletines_from_notas_trigger();


--
-- Name: notas update_notas_updated_at; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER update_notas_updated_at BEFORE UPDATE ON public.notas FOR EACH ROW EXECUTE FUNCTION public.update_updated_at_column();


--
-- Name: profiles update_profiles_updated_at; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER update_profiles_updated_at BEFORE UPDATE ON public.profiles FOR EACH ROW EXECUTE FUNCTION public.update_updated_at_column();


--
-- Name: anuncios anuncios_autor_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.anuncios
    ADD CONSTRAINT anuncios_autor_id_fkey FOREIGN KEY (autor_id) REFERENCES public.profiles(id) ON DELETE CASCADE;


--
-- Name: anuncios anuncios_grupo_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.anuncios
    ADD CONSTRAINT anuncios_grupo_id_fkey FOREIGN KEY (grupo_id) REFERENCES public.grupos(id) ON DELETE SET NULL;


--
-- Name: asignaciones_docentes asignaciones_docentes_asignatura_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.asignaciones_docentes
    ADD CONSTRAINT asignaciones_docentes_asignatura_id_fkey FOREIGN KEY (asignatura_id) REFERENCES public.asignaturas(id) ON DELETE CASCADE;


--
-- Name: asignaciones_docentes asignaciones_docentes_docente_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.asignaciones_docentes
    ADD CONSTRAINT asignaciones_docentes_docente_id_fkey FOREIGN KEY (docente_id) REFERENCES public.profiles(id) ON DELETE CASCADE;


--
-- Name: asignaciones_docentes asignaciones_docentes_grupo_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.asignaciones_docentes
    ADD CONSTRAINT asignaciones_docentes_grupo_id_fkey FOREIGN KEY (grupo_id) REFERENCES public.grupos(id) ON DELETE CASCADE;


--
-- Name: asistencias asistencias_asignatura_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.asistencias
    ADD CONSTRAINT asistencias_asignatura_id_fkey FOREIGN KEY (asignatura_id) REFERENCES public.asignaturas(id);


--
-- Name: asistencias asistencias_estudiante_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.asistencias
    ADD CONSTRAINT asistencias_estudiante_id_fkey FOREIGN KEY (estudiante_id) REFERENCES public.profiles(id) ON DELETE CASCADE;


--
-- Name: asistencias asistencias_grupo_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.asistencias
    ADD CONSTRAINT asistencias_grupo_id_fkey FOREIGN KEY (grupo_id) REFERENCES public.grupos(id) ON DELETE CASCADE;


--
-- Name: asistencias asistencias_registrado_por_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.asistencias
    ADD CONSTRAINT asistencias_registrado_por_fkey FOREIGN KEY (registrado_por) REFERENCES public.profiles(id);


--
-- Name: boletines boletines_estudiante_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.boletines
    ADD CONSTRAINT boletines_estudiante_id_fkey FOREIGN KEY (estudiante_id) REFERENCES public.profiles(id) ON DELETE CASCADE;


--
-- Name: boletines boletines_generado_por_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.boletines
    ADD CONSTRAINT boletines_generado_por_fkey FOREIGN KEY (generado_por) REFERENCES public.profiles(id);


--
-- Name: boletines boletines_grupo_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.boletines
    ADD CONSTRAINT boletines_grupo_id_fkey FOREIGN KEY (grupo_id) REFERENCES public.grupos(id) ON DELETE CASCADE;


--
-- Name: boletines boletines_periodo_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.boletines
    ADD CONSTRAINT boletines_periodo_id_fkey FOREIGN KEY (periodo_id) REFERENCES public.periodos(id) ON DELETE CASCADE;


--
-- Name: citaciones citaciones_creado_por_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.citaciones
    ADD CONSTRAINT citaciones_creado_por_fkey FOREIGN KEY (creado_por) REFERENCES public.profiles(id);


--
-- Name: citaciones citaciones_estudiante_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.citaciones
    ADD CONSTRAINT citaciones_estudiante_id_fkey FOREIGN KEY (estudiante_id) REFERENCES public.profiles(id) ON DELETE CASCADE;


--
-- Name: email_notifications_queue email_notifications_queue_destinatario_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.email_notifications_queue
    ADD CONSTRAINT email_notifications_queue_destinatario_id_fkey FOREIGN KEY (destinatario_id) REFERENCES public.profiles(id) ON DELETE CASCADE;


--
-- Name: email_notifications_queue email_notifications_queue_mensaje_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.email_notifications_queue
    ADD CONSTRAINT email_notifications_queue_mensaje_id_fkey FOREIGN KEY (mensaje_id) REFERENCES public.mensajes(id) ON DELETE CASCADE;


--
-- Name: email_notifications_queue email_notifications_queue_remitente_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.email_notifications_queue
    ADD CONSTRAINT email_notifications_queue_remitente_id_fkey FOREIGN KEY (remitente_id) REFERENCES public.profiles(id) ON DELETE CASCADE;


--
-- Name: estudiantes_grupos estudiantes_grupos_estudiante_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.estudiantes_grupos
    ADD CONSTRAINT estudiantes_grupos_estudiante_id_fkey FOREIGN KEY (estudiante_id) REFERENCES public.profiles(id) ON DELETE CASCADE;


--
-- Name: estudiantes_grupos estudiantes_grupos_grupo_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.estudiantes_grupos
    ADD CONSTRAINT estudiantes_grupos_grupo_id_fkey FOREIGN KEY (grupo_id) REFERENCES public.grupos(id) ON DELETE CASCADE;


--
-- Name: eventos eventos_creado_por_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.eventos
    ADD CONSTRAINT eventos_creado_por_fkey FOREIGN KEY (creado_por) REFERENCES public.profiles(id);


--
-- Name: eventos eventos_grupo_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.eventos
    ADD CONSTRAINT eventos_grupo_id_fkey FOREIGN KEY (grupo_id) REFERENCES public.grupos(id) ON DELETE SET NULL;


--
-- Name: grupos grupos_director_grupo_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.grupos
    ADD CONSTRAINT grupos_director_grupo_id_fkey FOREIGN KEY (director_grupo_id) REFERENCES public.profiles(id);


--
-- Name: grupos grupos_grado_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.grupos
    ADD CONSTRAINT grupos_grado_id_fkey FOREIGN KEY (grado_id) REFERENCES public.grados(id) ON DELETE CASCADE;


--
-- Name: horarios horarios_asignatura_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.horarios
    ADD CONSTRAINT horarios_asignatura_id_fkey FOREIGN KEY (asignatura_id) REFERENCES public.asignaturas(id) ON DELETE CASCADE;


--
-- Name: horarios horarios_docente_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.horarios
    ADD CONSTRAINT horarios_docente_id_fkey FOREIGN KEY (docente_id) REFERENCES public.profiles(id);


--
-- Name: horarios horarios_grupo_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.horarios
    ADD CONSTRAINT horarios_grupo_id_fkey FOREIGN KEY (grupo_id) REFERENCES public.grupos(id) ON DELETE CASCADE;


--
-- Name: mensajes mensajes_destinatario_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.mensajes
    ADD CONSTRAINT mensajes_destinatario_id_fkey FOREIGN KEY (destinatario_id) REFERENCES public.profiles(id) ON DELETE CASCADE;


--
-- Name: mensajes mensajes_remitente_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.mensajes
    ADD CONSTRAINT mensajes_remitente_id_fkey FOREIGN KEY (remitente_id) REFERENCES public.profiles(id) ON DELETE CASCADE;


--
-- Name: notas notas_asignatura_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.notas
    ADD CONSTRAINT notas_asignatura_id_fkey FOREIGN KEY (asignatura_id) REFERENCES public.asignaturas(id) ON DELETE CASCADE;


--
-- Name: notas notas_docente_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.notas
    ADD CONSTRAINT notas_docente_id_fkey FOREIGN KEY (docente_id) REFERENCES public.profiles(id);


--
-- Name: notas notas_estudiante_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.notas
    ADD CONSTRAINT notas_estudiante_id_fkey FOREIGN KEY (estudiante_id) REFERENCES public.profiles(id) ON DELETE CASCADE;


--
-- Name: notas notas_grupo_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.notas
    ADD CONSTRAINT notas_grupo_id_fkey FOREIGN KEY (grupo_id) REFERENCES public.grupos(id) ON DELETE CASCADE;


--
-- Name: notas notas_periodo_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.notas
    ADD CONSTRAINT notas_periodo_id_fkey FOREIGN KEY (periodo_id) REFERENCES public.periodos(id) ON DELETE CASCADE;


--
-- Name: padres_estudiantes padres_estudiantes_estudiante_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.padres_estudiantes
    ADD CONSTRAINT padres_estudiantes_estudiante_id_fkey FOREIGN KEY (estudiante_id) REFERENCES public.profiles(id) ON DELETE CASCADE;


--
-- Name: padres_estudiantes padres_estudiantes_padre_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.padres_estudiantes
    ADD CONSTRAINT padres_estudiantes_padre_id_fkey FOREIGN KEY (padre_id) REFERENCES public.profiles(id) ON DELETE CASCADE;


--
-- Name: permisos permisos_estudiante_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.permisos
    ADD CONSTRAINT permisos_estudiante_id_fkey FOREIGN KEY (estudiante_id) REFERENCES public.profiles(id) ON DELETE CASCADE;


--
-- Name: permisos permisos_revisado_por_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.permisos
    ADD CONSTRAINT permisos_revisado_por_fkey FOREIGN KEY (revisado_por) REFERENCES public.profiles(id);


--
-- Name: permisos permisos_solicitado_por_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.permisos
    ADD CONSTRAINT permisos_solicitado_por_fkey FOREIGN KEY (solicitado_por) REFERENCES public.profiles(id);


--
-- Name: profiles profiles_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.profiles
    ADD CONSTRAINT profiles_id_fkey FOREIGN KEY (id) REFERENCES auth.users(id) ON DELETE CASCADE;


--
-- Name: seguimientos seguimientos_estudiante_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.seguimientos
    ADD CONSTRAINT seguimientos_estudiante_id_fkey FOREIGN KEY (estudiante_id) REFERENCES public.profiles(id) ON DELETE CASCADE;


--
-- Name: seguimientos seguimientos_registrado_por_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.seguimientos
    ADD CONSTRAINT seguimientos_registrado_por_fkey FOREIGN KEY (registrado_por) REFERENCES public.profiles(id);


--
-- Name: asignaciones_docentes Admin modify asignaciones; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Admin modify asignaciones" ON public.asignaciones_docentes USING (COALESCE((public.get_user_role() = ANY (ARRAY['administrador'::public.user_role, 'administrativo'::public.user_role])), false));


--
-- Name: asignaturas Admin modify asignaturas; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Admin modify asignaturas" ON public.asignaturas USING ((EXISTS ( SELECT 1
   FROM public.profiles
  WHERE ((profiles.id = auth.uid()) AND (profiles.rol = ANY (ARRAY['administrador'::public.user_role, 'administrativo'::public.user_role]))))));


--
-- Name: estudiantes_grupos Admin modify estudiantes_grupos; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Admin modify estudiantes_grupos" ON public.estudiantes_grupos USING (COALESCE((public.get_user_role() = ANY (ARRAY['administrador'::public.user_role, 'administrativo'::public.user_role])), false));


--
-- Name: grados Admin modify grados; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Admin modify grados" ON public.grados USING ((EXISTS ( SELECT 1
   FROM public.profiles
  WHERE ((profiles.id = auth.uid()) AND (profiles.rol = ANY (ARRAY['administrador'::public.user_role, 'administrativo'::public.user_role]))))));


--
-- Name: grupos Admin modify grupos; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Admin modify grupos" ON public.grupos USING ((EXISTS ( SELECT 1
   FROM public.profiles
  WHERE ((profiles.id = auth.uid()) AND (profiles.rol = ANY (ARRAY['administrador'::public.user_role, 'administrativo'::public.user_role]))))));


--
-- Name: padres_estudiantes Admin modify padres_estudiantes; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Admin modify padres_estudiantes" ON public.padres_estudiantes USING (COALESCE((public.get_user_role() = ANY (ARRAY['administrador'::public.user_role, 'administrativo'::public.user_role])), false));


--
-- Name: periodos Admin modify periodos; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Admin modify periodos" ON public.periodos USING ((EXISTS ( SELECT 1
   FROM public.profiles
  WHERE ((profiles.id = auth.uid()) AND (profiles.rol = ANY (ARRAY['administrador'::public.user_role, 'administrativo'::public.user_role]))))));


--
-- Name: anuncios Admin staff view all announcements; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Admin staff view all announcements" ON public.anuncios FOR SELECT USING (COALESCE((public.get_user_role() = ANY (ARRAY['administrador'::public.user_role, 'administrativo'::public.user_role])), false));


--
-- Name: asistencias Admin staff view all attendance; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Admin staff view all attendance" ON public.asistencias FOR SELECT USING ((EXISTS ( SELECT 1
   FROM public.profiles p
  WHERE ((p.id = ( SELECT auth.uid() AS uid)) AND (p.rol = ANY (ARRAY['administrador'::public.user_role, 'administrativo'::public.user_role]))))));


--
-- Name: boletines Admin staff view all boletines; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Admin staff view all boletines" ON public.boletines FOR SELECT USING ((EXISTS ( SELECT 1
   FROM public.profiles p
  WHERE ((p.id = ( SELECT auth.uid() AS uid)) AND (p.rol = ANY (ARRAY['administrador'::public.user_role, 'administrativo'::public.user_role]))))));


--
-- Name: citaciones Admin staff view all citaciones; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Admin staff view all citaciones" ON public.citaciones FOR SELECT TO authenticated USING ((EXISTS ( SELECT 1
   FROM public.profiles p
  WHERE ((p.id = ( SELECT auth.uid() AS uid)) AND (p.rol = ANY (ARRAY['administrador'::public.user_role, 'administrativo'::public.user_role]))))));


--
-- Name: eventos Admin staff view all events; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Admin staff view all events" ON public.eventos FOR SELECT USING ((( SELECT auth.uid() AS uid) IN ( SELECT p.id
   FROM public.profiles p
  WHERE (p.rol = ANY (ARRAY['administrador'::public.user_role, 'administrativo'::public.user_role])))));


--
-- Name: permisos Admin staff view all permissions; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Admin staff view all permissions" ON public.permisos FOR SELECT USING (COALESCE((public.get_user_role() = ANY (ARRAY['administrador'::public.user_role, 'administrativo'::public.user_role])), false));


--
-- Name: asignaciones_docentes Admin staff view asignaciones_docentes; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Admin staff view asignaciones_docentes" ON public.asignaciones_docentes FOR SELECT USING (COALESCE((public.get_user_role() = ANY (ARRAY['administrador'::public.user_role, 'administrativo'::public.user_role])), false));


--
-- Name: estudiantes_grupos Admin staff view estudiantes_grupos; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Admin staff view estudiantes_grupos" ON public.estudiantes_grupos FOR SELECT USING (COALESCE((public.get_user_role() = ANY (ARRAY['administrador'::public.user_role, 'administrativo'::public.user_role])), false));


--
-- Name: profiles Admins can view all profiles; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Admins can view all profiles" ON public.profiles FOR SELECT USING (public.is_admin());


--
-- Name: email_notifications_queue Admins read email notifications queue; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Admins read email notifications queue" ON public.email_notifications_queue FOR SELECT USING (public.is_admin());


--
-- Name: feature_flags Admins read feature flags; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Admins read feature flags" ON public.feature_flags FOR SELECT USING (public.is_admin());


--
-- Name: permisos Create permissions; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Create permissions" ON public.permisos FOR INSERT WITH CHECK (((solicitado_por = ( SELECT auth.uid() AS uid)) AND ((estudiante_id = ( SELECT auth.uid() AS uid)) OR (EXISTS ( SELECT 1
   FROM public.padres_estudiantes pe
  WHERE ((pe.padre_id = ( SELECT auth.uid() AS uid)) AND (pe.estudiante_id = permisos.estudiante_id)))))));


--
-- Name: profiles Enable insert for authenticated users (for trigger); Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Enable insert for authenticated users (for trigger)" ON public.profiles FOR INSERT TO authenticated WITH CHECK ((( SELECT auth.uid() AS uid) = id));


--
-- Name: profiles Enable read access for own profile; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Enable read access for own profile" ON public.profiles FOR SELECT USING ((( SELECT auth.uid() AS uid) = id));


--
-- Name: profiles Enable update for users based on id; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Enable update for users based on id" ON public.profiles FOR UPDATE USING ((( SELECT auth.uid() AS uid) = id)) WITH CHECK ((( SELECT auth.uid() AS uid) = id));


--
-- Name: profiles Only admins modify profiles; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Only admins modify profiles" ON public.profiles USING (public.is_admin()) WITH CHECK (public.is_admin());


--
-- Name: asistencias Parents view children attendance; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Parents view children attendance" ON public.asistencias FOR SELECT USING ((EXISTS ( SELECT 1
   FROM public.padres_estudiantes
  WHERE ((padres_estudiantes.padre_id = ( SELECT auth.uid() AS uid)) AND (padres_estudiantes.estudiante_id = asistencias.estudiante_id)))));


--
-- Name: boletines Parents view children boletines; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Parents view children boletines" ON public.boletines FOR SELECT USING ((EXISTS ( SELECT 1
   FROM public.padres_estudiantes pe
  WHERE ((pe.padre_id = ( SELECT auth.uid() AS uid)) AND (pe.estudiante_id = boletines.estudiante_id)))));


--
-- Name: citaciones Parents view children citaciones; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Parents view children citaciones" ON public.citaciones FOR SELECT USING ((EXISTS ( SELECT 1
   FROM public.padres_estudiantes
  WHERE ((padres_estudiantes.padre_id = ( SELECT auth.uid() AS uid)) AND (padres_estudiantes.estudiante_id = citaciones.estudiante_id)))));


--
-- Name: estudiantes_grupos Parents view children estudiantes_grupos; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Parents view children estudiantes_grupos" ON public.estudiantes_grupos FOR SELECT USING ((EXISTS ( SELECT 1
   FROM public.padres_estudiantes pe
  WHERE ((pe.padre_id = ( SELECT auth.uid() AS uid)) AND (pe.estudiante_id = estudiantes_grupos.estudiante_id)))));


--
-- Name: notas Parents view children grades; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Parents view children grades" ON public.notas FOR SELECT USING ((EXISTS ( SELECT 1
   FROM public.padres_estudiantes
  WHERE ((padres_estudiantes.padre_id = ( SELECT auth.uid() AS uid)) AND (padres_estudiantes.estudiante_id = notas.estudiante_id)))));


--
-- Name: seguimientos Parents view children seguimientos; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Parents view children seguimientos" ON public.seguimientos FOR SELECT USING ((EXISTS ( SELECT 1
   FROM public.padres_estudiantes
  WHERE ((padres_estudiantes.padre_id = ( SELECT auth.uid() AS uid)) AND (padres_estudiantes.estudiante_id = seguimientos.estudiante_id)))));


--
-- Name: profiles Parents view their children; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Parents view their children" ON public.profiles FOR SELECT USING ((EXISTS ( SELECT 1
   FROM public.padres_estudiantes
  WHERE ((padres_estudiantes.padre_id = ( SELECT auth.uid() AS uid)) AND (padres_estudiantes.estudiante_id = profiles.id)))));


--
-- Name: asignaturas Public read asignaturas; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Public read asignaturas" ON public.asignaturas FOR SELECT USING (true);


--
-- Name: grados Public read grados; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Public read grados" ON public.grados FOR SELECT USING (true);


--
-- Name: grupos Public read grupos; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Public read grupos" ON public.grupos FOR SELECT USING (true);


--
-- Name: horarios Public read horarios; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Public read horarios" ON public.horarios FOR SELECT USING (true);


--
-- Name: periodos Public read periodos; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Public read periodos" ON public.periodos FOR SELECT USING (true);


--
-- Name: padres_estudiantes Read own padres_estudiantes; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Read own padres_estudiantes" ON public.padres_estudiantes FOR SELECT USING (((padre_id = ( SELECT auth.uid() AS uid)) OR (estudiante_id = ( SELECT auth.uid() AS uid)) OR COALESCE((public.get_user_role() = ANY (ARRAY['administrador'::public.user_role, 'administrativo'::public.user_role])), false)));


--
-- Name: mensajes Send messages; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Send messages" ON public.mensajes FOR INSERT WITH CHECK (((remitente_id = ( SELECT auth.uid() AS uid)) AND (COALESCE((public.get_user_role() = ANY (ARRAY['administrador'::public.user_role, 'administrativo'::public.user_role, 'docente'::public.user_role])), false) OR ((public.get_user_role() = 'estudiante'::public.user_role) AND (EXISTS ( SELECT 1
   FROM public.profiles p
  WHERE ((p.id = mensajes.destinatario_id) AND (p.rol = 'docente'::public.user_role))))) OR ((public.get_user_role() = 'padre'::public.user_role) AND (EXISTS ( SELECT 1
   FROM public.profiles p
  WHERE ((p.id = mensajes.destinatario_id) AND (p.rol = ANY (ARRAY['docente'::public.user_role, 'administrativo'::public.user_role, 'administrador'::public.user_role])))))))));


--
-- Name: eventos Staff can delete events; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Staff can delete events" ON public.eventos FOR DELETE USING (((creado_por = ( SELECT auth.uid() AS uid)) OR (( SELECT p.rol
   FROM public.profiles p
  WHERE (p.id = ( SELECT auth.uid() AS uid))) = ANY (ARRAY['administrador'::public.user_role, 'administrativo'::public.user_role]))));


--
-- Name: eventos Staff can insert events; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Staff can insert events" ON public.eventos FOR INSERT WITH CHECK (((( SELECT auth.uid() AS uid) IS NOT NULL) AND (( SELECT p.rol
   FROM public.profiles p
  WHERE (p.id = ( SELECT auth.uid() AS uid))) = ANY (ARRAY['docente'::public.user_role, 'administrativo'::public.user_role, 'administrador'::public.user_role]))));


--
-- Name: eventos Staff can update events; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Staff can update events" ON public.eventos FOR UPDATE USING (((creado_por = ( SELECT auth.uid() AS uid)) OR (( SELECT p.rol
   FROM public.profiles p
  WHERE (p.id = ( SELECT auth.uid() AS uid))) = ANY (ARRAY['administrador'::public.user_role, 'administrativo'::public.user_role])))) WITH CHECK (((creado_por = ( SELECT auth.uid() AS uid)) OR (( SELECT p.rol
   FROM public.profiles p
  WHERE (p.id = ( SELECT auth.uid() AS uid))) = ANY (ARRAY['administrador'::public.user_role, 'administrativo'::public.user_role]))));


--
-- Name: anuncios Staff create announcements; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Staff create announcements" ON public.anuncios FOR INSERT WITH CHECK ((EXISTS ( SELECT 1
   FROM public.profiles p
  WHERE ((p.id = ( SELECT auth.uid() AS uid)) AND (p.rol = ANY (ARRAY['docente'::public.user_role, 'administrativo'::public.user_role, 'administrador'::public.user_role]))))));


--
-- Name: anuncios Staff delete announcements; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Staff delete announcements" ON public.anuncios FOR DELETE USING (((autor_id = ( SELECT auth.uid() AS uid)) OR COALESCE((public.get_user_role() = ANY (ARRAY['administrador'::public.user_role, 'administrativo'::public.user_role])), false)));


--
-- Name: boletines Staff manage boletines; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Staff manage boletines" ON public.boletines USING ((EXISTS ( SELECT 1
   FROM public.profiles
  WHERE ((profiles.id = auth.uid()) AND (profiles.rol = ANY (ARRAY['administrador'::public.user_role, 'administrativo'::public.user_role]))))));


--
-- Name: citaciones Staff manage citaciones; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Staff manage citaciones" ON public.citaciones USING ((EXISTS ( SELECT 1
   FROM public.profiles
  WHERE ((profiles.id = auth.uid()) AND (profiles.rol = ANY (ARRAY['docente'::public.user_role, 'administrativo'::public.user_role, 'administrador'::public.user_role]))))));


--
-- Name: seguimientos Staff manage seguimientos; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Staff manage seguimientos" ON public.seguimientos USING ((EXISTS ( SELECT 1
   FROM public.profiles
  WHERE ((profiles.id = auth.uid()) AND (profiles.rol = ANY (ARRAY['docente'::public.user_role, 'administrativo'::public.user_role, 'administrador'::public.user_role]))))));


--
-- Name: permisos Staff review permissions; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Staff review permissions" ON public.permisos FOR UPDATE USING (COALESCE((public.get_user_role() = ANY (ARRAY['administrador'::public.user_role, 'administrativo'::public.user_role])), false)) WITH CHECK (COALESCE((public.get_user_role() = ANY (ARRAY['administrador'::public.user_role, 'administrativo'::public.user_role])), false));


--
-- Name: anuncios Staff update announcements; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Staff update announcements" ON public.anuncios FOR UPDATE USING (((autor_id = ( SELECT auth.uid() AS uid)) OR COALESCE((public.get_user_role() = ANY (ARRAY['administrador'::public.user_role, 'administrativo'::public.user_role])), false))) WITH CHECK (((autor_id = ( SELECT auth.uid() AS uid)) OR COALESCE((public.get_user_role() = ANY (ARRAY['administrador'::public.user_role, 'administrativo'::public.user_role])), false)));


--
-- Name: notas Staff view all grades; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Staff view all grades" ON public.notas FOR SELECT USING ((EXISTS ( SELECT 1
   FROM public.profiles
  WHERE ((profiles.id = auth.uid()) AND (profiles.rol = ANY (ARRAY['administrador'::public.user_role, 'administrativo'::public.user_role]))))));


--
-- Name: asistencias Students view own attendance; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Students view own attendance" ON public.asistencias FOR SELECT USING ((estudiante_id = ( SELECT auth.uid() AS uid)));


--
-- Name: boletines Students view own boletines; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Students view own boletines" ON public.boletines FOR SELECT USING ((estudiante_id = ( SELECT auth.uid() AS uid)));


--
-- Name: citaciones Students view own citaciones; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Students view own citaciones" ON public.citaciones FOR SELECT USING ((estudiante_id = ( SELECT auth.uid() AS uid)));


--
-- Name: estudiantes_grupos Students view own estudiantes_grupos; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Students view own estudiantes_grupos" ON public.estudiantes_grupos FOR SELECT USING ((estudiante_id = ( SELECT auth.uid() AS uid)));


--
-- Name: notas Students view own grades; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Students view own grades" ON public.notas FOR SELECT USING ((estudiante_id = ( SELECT auth.uid() AS uid)));


--
-- Name: seguimientos Students view own seguimientos; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Students view own seguimientos" ON public.seguimientos FOR SELECT USING ((estudiante_id = ( SELECT auth.uid() AS uid)));


--
-- Name: asistencias Teachers manage attendance; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Teachers manage attendance" ON public.asistencias USING ((EXISTS ( SELECT 1
   FROM public.asignaciones_docentes
  WHERE ((asignaciones_docentes.docente_id = ( SELECT auth.uid() AS uid)) AND (asignaciones_docentes.grupo_id = asistencias.grupo_id)))));


--
-- Name: notas Teachers manage their subject grades; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Teachers manage their subject grades" ON public.notas USING ((EXISTS ( SELECT 1
   FROM public.asignaciones_docentes
  WHERE ((asignaciones_docentes.docente_id = ( SELECT auth.uid() AS uid)) AND (asignaciones_docentes.grupo_id = notas.grupo_id) AND (asignaciones_docentes.asignatura_id = notas.asignatura_id)))));


--
-- Name: estudiantes_grupos Teachers view assigned estudiantes_grupos; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Teachers view assigned estudiantes_grupos" ON public.estudiantes_grupos FOR SELECT USING ((EXISTS ( SELECT 1
   FROM public.asignaciones_docentes ad
  WHERE ((ad.docente_id = ( SELECT auth.uid() AS uid)) AND (ad.grupo_id = estudiantes_grupos.grupo_id)))));


--
-- Name: padres_estudiantes Teachers view assigned padres_estudiantes; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Teachers view assigned padres_estudiantes" ON public.padres_estudiantes FOR SELECT USING (((public.get_user_role() = 'docente'::public.user_role) AND public.teacher_has_student_in_assigned_group(estudiante_id)));


--
-- Name: asignaciones_docentes Teachers view own asignaciones_docentes; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Teachers view own asignaciones_docentes" ON public.asignaciones_docentes FOR SELECT USING ((docente_id = ( SELECT auth.uid() AS uid)));


--
-- Name: profiles Teachers view parents of assigned students; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Teachers view parents of assigned students" ON public.profiles FOR SELECT USING (((public.get_user_role() = 'docente'::public.user_role) AND (rol = 'padre'::public.user_role) AND (EXISTS ( SELECT 1
   FROM public.padres_estudiantes pe
  WHERE ((pe.padre_id = profiles.id) AND public.teacher_has_student_in_assigned_group(pe.estudiante_id))))));


--
-- Name: profiles Teachers view their students; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Teachers view their students" ON public.profiles FOR SELECT USING ((public.is_docente() AND ((rol = 'estudiante'::public.user_role) AND (EXISTS ( SELECT 1
   FROM (public.estudiantes_grupos eg
     JOIN public.asignaciones_docentes ad ON ((ad.grupo_id = eg.grupo_id)))
  WHERE ((eg.estudiante_id = profiles.id) AND (ad.docente_id = auth.uid())))))));


--
-- Name: mensajes Update received messages; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Update received messages" ON public.mensajes FOR UPDATE USING ((destinatario_id = ( SELECT auth.uid() AS uid)));


--
-- Name: profiles Users can view active profiles for messaging; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Users can view active profiles for messaging" ON public.profiles FOR SELECT USING (((( SELECT auth.uid() AS uid) IS NOT NULL) AND (activo = true)));


--
-- Name: profiles Users can view own profile; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Users can view own profile" ON public.profiles FOR SELECT USING ((( SELECT auth.uid() AS uid) = id));


--
-- Name: anuncios Users view targeted active announcements; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Users view targeted active announcements" ON public.anuncios FOR SELECT USING ((((fecha_expiracion IS NULL) OR (fecha_expiracion > now())) AND ((destinatarios IS NULL) OR (array_length(destinatarios, 1) IS NULL) OR (destinatarios @> ARRAY['todos'::text]) OR (destinatarios @> ARRAY[(public.get_user_role())::text]))));


--
-- Name: eventos Users view targeted events; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Users view targeted events" ON public.eventos FOR SELECT USING (((destinatarios IS NULL) OR (array_length(destinatarios, 1) IS NULL) OR (destinatarios @> ARRAY['todos'::text]) OR (destinatarios @> ARRAY[COALESCE(( SELECT (p.rol)::text AS rol
   FROM public.profiles p
  WHERE (p.id = ( SELECT auth.uid() AS uid))), 'estudiante'::text)])));


--
-- Name: mensajes View own messages; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "View own messages" ON public.mensajes FOR SELECT USING (((remitente_id = ( SELECT auth.uid() AS uid)) OR (destinatario_id = ( SELECT auth.uid() AS uid))));


--
-- Name: permisos View own permissions; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "View own permissions" ON public.permisos FOR SELECT USING (((estudiante_id = ( SELECT auth.uid() AS uid)) OR (solicitado_por = ( SELECT auth.uid() AS uid)) OR (EXISTS ( SELECT 1
   FROM public.padres_estudiantes pe
  WHERE ((pe.padre_id = ( SELECT auth.uid() AS uid)) AND (pe.estudiante_id = permisos.estudiante_id))))));


--
-- Name: anuncios; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.anuncios ENABLE ROW LEVEL SECURITY;

--
-- Name: asignaciones_docentes; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.asignaciones_docentes ENABLE ROW LEVEL SECURITY;

--
-- Name: asignaturas; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.asignaturas ENABLE ROW LEVEL SECURITY;

--
-- Name: asistencias; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.asistencias ENABLE ROW LEVEL SECURITY;

--
-- Name: boletines; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.boletines ENABLE ROW LEVEL SECURITY;

--
-- Name: citaciones; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.citaciones ENABLE ROW LEVEL SECURITY;

--
-- Name: email_notifications_queue; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.email_notifications_queue ENABLE ROW LEVEL SECURITY;

--
-- Name: estudiantes_grupos; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.estudiantes_grupos ENABLE ROW LEVEL SECURITY;

--
-- Name: eventos; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.eventos ENABLE ROW LEVEL SECURITY;

--
-- Name: grados; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.grados ENABLE ROW LEVEL SECURITY;

--
-- Name: grupos; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.grupos ENABLE ROW LEVEL SECURITY;

--
-- Name: horarios; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.horarios ENABLE ROW LEVEL SECURITY;

--
-- Name: mensajes; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.mensajes ENABLE ROW LEVEL SECURITY;

--
-- Name: notas; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.notas ENABLE ROW LEVEL SECURITY;

--
-- Name: padres_estudiantes; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.padres_estudiantes ENABLE ROW LEVEL SECURITY;

--
-- Name: periodos; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.periodos ENABLE ROW LEVEL SECURITY;

--
-- Name: permisos; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.permisos ENABLE ROW LEVEL SECURITY;

--
-- Name: profiles; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;

--
-- Name: seguimientos; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.seguimientos ENABLE ROW LEVEL SECURITY;

--
-- PostgreSQL database dump complete
--



-- =====================================================
-- Cross-schema trigger (not captured by pg_dump --schema=public)
-- =====================================================
DROP TRIGGER IF EXISTS on_auth_user_created ON auth.users;
CREATE TRIGGER on_auth_user_created
    AFTER INSERT ON auth.users
    FOR EACH ROW EXECUTE FUNCTION public.handle_new_user();

-- =====================================================
-- Reference data (from base schema; schema-only dump omits it)
-- =====================================================
INSERT INTO public.grados (nombre, nivel) VALUES
    ('0°', 'Preescolar'),
    ('1°', 'Primaria'),
    ('2°', 'Primaria'),
    ('3°', 'Primaria'),
    ('4°', 'Primaria'),
    ('5°', 'Primaria'),
    ('6°', 'Secundaria'),
    ('7°', 'Secundaria'),
    ('8°', 'Secundaria'),
    ('9°', 'Secundaria'),
    ('10°', 'Secundaria'),
    ('11°', 'Secundaria')
ON CONFLICT DO NOTHING;

INSERT INTO public.asignaturas (nombre, codigo) VALUES
    ('Matemáticas', 'MAT'),
    ('Contabilidad', 'CON'),
    ('Español', 'ESP'),
    ('Plan Lector', 'PLE'),
    ('Ciencias Naturales', 'CNA'),
    ('Biología', 'BIO'),
    ('Química', 'QUI'),
    ('Ciencias Sociales', 'CSO'),
    ('Democracia', 'DEM'),
    ('Geografía', 'GEO'),
    ('Historia', 'HIS'),
    ('Ciencias Políticas', 'CPO'),
    ('Filosofía', 'FIL'),
    ('Inglés', 'ING'),
    ('Educación Física', 'EFI'),
    ('Artes', 'ART'),
    ('Ética y Valores', 'ETI'),
    ('Religión', 'REL'),
    ('Tics', 'TIC')
ON CONFLICT DO NOTHING;

INSERT INTO public.periodos (nombre, numero, año_academico, fecha_inicio, fecha_fin) VALUES
    ('Primer Periodo', 1, 2026, '2026-02-01', '2026-04-30'),
    ('Segundo Periodo', 2, 2026, '2026-05-01', '2026-08-30'),
    ('Tercer Periodo', 3, 2026, '2026-09-01', '2026-11-30')
ON CONFLICT DO NOTHING;

-- migrate:down
-- DESTRUCTIVO: revierte el baseline completo. Pierde todos los objetos de public.
-- Preserva schema_migrations para que dbmate conserve el tracking.
CREATE SCHEMA IF NOT EXISTS _dbmate_preserve;
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM information_schema.tables WHERE table_schema='public' AND table_name='schema_migrations') THEN
    EXECUTE 'ALTER TABLE public.schema_migrations SET SCHEMA _dbmate_preserve';
  END IF;
END $$;
DROP SCHEMA IF EXISTS public CASCADE;
CREATE SCHEMA public;
GRANT ALL ON SCHEMA public TO postgres;
GRANT ALL ON SCHEMA public TO public;
COMMENT ON SCHEMA public IS 'standard public schema';
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM information_schema.tables WHERE table_schema='_dbmate_preserve' AND table_name='schema_migrations') THEN
    EXECUTE 'ALTER TABLE _dbmate_preserve.schema_migrations SET SCHEMA public';
  END IF;
END $$;
DROP SCHEMA IF EXISTS _dbmate_preserve;
