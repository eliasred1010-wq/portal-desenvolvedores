-- ============================================================================
-- RTM - DESENVOLVEDORES COMERCIAIS - r02 SEGURANCA E FUNCOES
-- Rodar no SQL Editor do Supabase do merch, inteiro, DEPOIS do r01.
-- Pode rodar de novo sem problema (so troca as funcoes pela versao deste
-- arquivo). Nao toca em nada do merch (pasta "public").
--
-- COMO O ACESSO FUNCIONA
--   As tabelas do rtm continuam FECHADAS. O app e o painel nunca leem nem
--   gravam tabela direto: so chamam as funcoes abaixo. Cada funcao confere
--   primeiro QUEM esta chamando:
--     - desenvolvedor: a conta esta em rtm.desenvolvedores, ligada e ativa;
--     - coordenador:   a conta esta em rtm.coordenadores, ativa.
--   Qualquer outra conta logada no projeto (repositor, lider, gerente do
--   merch, ou alguem que criou conta pelo app) recebe "sem acesso ao RTM".
--   Quem nao esta logado nao chega nem a enxergar as funcoes.
--
-- FUNCOES DO APP (desenvolvedor)
--   quem_sou              1o acesso: liga a conta ao cadastro e diz o papel
--   trocar_minha_senha    cria a senha propria (sai da senha padrao)
--   sincronizar           roteiro dele + clientes proximos + mensagens
--                         (e, se pedir, as visitas dele para restaurar)
--   gravar_visitas        envia visitas (regrava sem apagar o ja coletado)
--   minhas_visitas        o historico dele
--   registrar_recibos     recebeu / leu as mensagens
--   diagnostico           teste de conexao
--
-- FUNCOES DO PAINEL (coordenador)
--   quem_sou, diagnostico
--   desenvolvedores_lista, desenvolvedor_salvar, voltar_senha_padrao
--   publicar_roteiro, roteiros, roteiro_completo
--   visitas_todas
--   mensagem_gravar, mensagem_apagar, mensagens_painel
--
-- As respostas tem o MESMO formato do Apps Script (mesmos nomes de campo),
-- para o app e o painel mudarem o minimo possivel.
-- ============================================================================

do $$
begin
  if to_regclass('rtm.desenvolvedores') is null then
    raise exception 'PARE AQUI: rode o r01-esquema antes deste arquivo. Nada foi alterado.';
  end if;
end $$;

begin;

-- ============================================================================
-- 1. AJUDANTES (internos, ninguem de fora chama)
-- ============================================================================

-- texto sem espacos; vazio vira nulo
create or replace function rtm._t(j jsonb, k text) returns text
language sql immutable set search_path = '' as $$
  select nullif(btrim(j ->> k), '')
$$;

-- numero; aceita virgula; o que nao for numero vira nulo
create or replace function rtm._n(t text) returns double precision
language sql immutable set search_path = '' as $$
  select case when btrim(t) ~ '^-?[0-9]+([.,][0-9]+)?$'
              then replace(btrim(t), ',', '.')::double precision end
$$;

-- hora hh:mm ou hh:mm:ss
create or replace function rtm._hora(t text) returns time
language sql immutable set search_path = '' as $$
  select case when btrim(t) ~ '^([01]?[0-9]|2[0-3]):[0-5][0-9](:[0-5][0-9])?$'
              then btrim(t)::time end
$$;

-- data aaaa-mm-dd ou dd/mm/aaaa; data impossivel (31/02) vira nulo
create or replace function rtm._data(t text) returns date
language plpgsql immutable set search_path = '' as $$
declare m text[];
begin
  if t is null then return null; end if;
  m := regexp_match(btrim(t), '^([0-9]{4})-([0-9]{2})-([0-9]{2})');
  if m is not null then return make_date(m[1]::int, m[2]::int, m[3]::int); end if;
  m := regexp_match(btrim(t), '^([0-9]{1,2})/([0-9]{1,2})/([0-9]{4})');
  if m is not null then return make_date(m[3]::int, m[2]::int, m[1]::int); end if;
  return null;
exception when others then
  return null;
end $$;

-- momento ISO (o "iso" do app)
create or replace function rtm._momento(t text) returns timestamptz
language plpgsql stable set search_path = '' as $$
begin
  if t is null or btrim(t) = '' then return null; end if;
  return btrim(t)::timestamptz;
exception when others then
  return null;
end $$;

-- CNPJ: tira pontos, barra, traco e espacos; letras ficam em maiusculas
-- (a Receita passou a emitir CNPJ com letras nas 12 primeiras posicoes).
-- Se for so numero e o Sheets ou o JavaScript comeu o zero da frente,
-- completa ate 14 digitos.
create or replace function rtm._cnpj(t text) returns text
language sql immutable set search_path = '' as $$
  select case
           when d = '' then null
           when d ~ '^[0-9]+$' and length(d) < 14 then lpad(d, 14, '0')
           else d end
    from (select regexp_replace(upper(coalesce(t, '')), '[^0-9A-Z]', '', 'g') as d) x
$$;

-- CNPJ valido: 14 posicoes, 12 numeros ou letras + 2 digitos verificadores
-- que batem (mesma conta para o numerico e para o com letras).
create or replace function rtm._cnpj_ok(t text) returns boolean
language plpgsql immutable set search_path = '' as $$
declare
  pesos1 constant int[] := array[5,4,3,2,9,8,7,6,5,4,3,2];
  pesos2 constant int[] := array[6,5,4,3,2,9,8,7,6,5,4,3,2];
  s int; dv1 int; dv2 int; i int;
begin
  if t is null or t !~ '^[0-9A-Z]{12}[0-9]{2}$' or t ~ '^(.)\1{13}$' then return false; end if;
  s := 0;
  for i in 1..12 loop s := s + (ascii(substr(t, i, 1)) - 48) * pesos1[i]; end loop;
  dv1 := case when s % 11 < 2 then 0 else 11 - s % 11 end;
  s := 0;
  for i in 1..12 loop s := s + (ascii(substr(t, i, 1)) - 48) * pesos2[i]; end loop;
  s := s + dv1 * pesos2[13];
  dv2 := case when s % 11 < 2 then 0 else 11 - s % 11 end;
  return substr(t, 13, 1)::int = dv1 and substr(t, 14, 1)::int = dv2;
end $$;

-- As tabelas aceitam o CNPJ com letras (no r01 era so numero).
alter table rtm.visitas drop constraint if exists visitas_cnpj_check;
alter table rtm.visitas add constraint visitas_cnpj_check check (cnpj ~ '^[0-9A-Z]{12}[0-9]{2}$');
alter table rtm.roteiro drop constraint if exists roteiro_cnpj_check;
alter table rtm.roteiro add constraint roteiro_cnpj_check check (cnpj ~ '^[0-9A-Z]{12}[0-9]{2}$');

-- quem esta chamando
create or replace function rtm._email_logado() returns text
language sql stable security definer set search_path = '' as $$
  select lower(u.email) from auth.users u where u.id = auth.uid()
$$;

create or replace function rtm._meu_dev() returns uuid
language sql stable security definer set search_path = '' as $$
  select d.id from rtm.desenvolvedores d
   where d.auth_id = auth.uid() and d.ativo
$$;

create or replace function rtm._meu_coord() returns uuid
language sql stable security definer set search_path = '' as $$
  select c.id from rtm.coordenadores c
   where c.auth_id = auth.uid() and c.ativo
$$;

create or replace function rtm._exige_dev() returns uuid
language plpgsql stable security definer set search_path = '' as $$
declare v uuid;
begin
  if auth.uid() is null then raise exception 'Entre com seu usuario e senha.'; end if;
  v := rtm._meu_dev();
  if v is null then
    raise exception 'Sem acesso ao RTM: esta conta nao e de um desenvolvedor ativo. Fale com o coordenador.';
  end if;
  return v;
end $$;

create or replace function rtm._exige_coord() returns uuid
language plpgsql stable security definer set search_path = '' as $$
declare v uuid;
begin
  if auth.uid() is null then raise exception 'Entre com seu usuario e senha.'; end if;
  v := rtm._meu_coord();
  if v is null then
    raise exception 'Sem acesso ao painel do RTM: esta conta nao e de um coordenador.';
  end if;
  return v;
end $$;

-- uma visita no formato que o app e o painel ja usam
create or replace function rtm._visita_json(v rtm.visitas, p_login text default null) returns jsonb
language sql immutable set search_path = '' as $$
  select jsonb_build_object(
    'cnpj', v.cnpj, 'nome', coalesce(v.nome, ''), 'existe', coalesce(v.existe, ''),
    'dias', coalesce(to_jsonb(v.dias), '[]'::jsonb), 'diasTexto', coalesce(v.dias_texto, ''),
    'abre', coalesce(to_char(v.abre, 'HH24:MI'), ''), 'fecha', coalesce(to_char(v.fecha, 'HH24:MI'), ''),
    'canal', coalesce(v.canal, ''), 'cadBand', coalesce(v.cad_band, ''),
    'vende', coalesce(v.vende, ''), 'fornec', coalesce(v.fornec, ''),
    'interesse', coalesce(v.interesse, ''), 'sac', coalesce(v.sac, ''),
    'sacProt', coalesce(v.sac_protocolo, ''), 'motivo', coalesce(v.motivo, ''),
    'esteveNoLocal', coalesce(v.esteve_no_local, ''),
    'cancelada', coalesce(v.existe, '') = 'Visita cancelada',
    'reagendadoPara', v.reagendado_para,
    'tel', coalesce(v.tel, ''), 'obs', coalesce(v.obs, '')
  ) || jsonb_build_object(
    'dev', coalesce(v.dev, ''), 'email', coalesce(v.email, ''),
    'devLogin', p_login,
    'rota', coalesce(v.rota, ''), 'sv', coalesce(v.sv, ''), 'consultor', coalesce(v.consultor, ''),
    'bairro', coalesce(v.bairro, ''), 'cep', coalesce(v.cep, ''),
    'endereco', coalesce(v.endereco, ''), 'cnae', coalesce(v.cnae, ''),
    'diaRoteiro', v.dia_roteiro, 'dataPlan', coalesce(v.data_plan, ''), 'dowPlan', coalesce(v.dow_plan, ''),
    'data', coalesce(to_char(v.data, 'DD/MM/YYYY'), ''),
    'inicioHora', coalesce(to_char(v.inicio_hora, 'HH24:MI'), ''),
    'hora', coalesce(to_char(v.hora, 'HH24:MI'), ''),
    'duracaoMin', v.duracao_min, 'duracaoSeg', v.duracao_seg,
    'dow', coalesce(v.dow, ''), 'noPrazo', coalesce(v.no_prazo, false)
  ) || jsonb_build_object(
    'latRef', v.lat_ref, 'lonRef', v.lon_ref, 'dist', v.dist,
    'gps', case when v.gps_lat is null then null
                else jsonb_build_object('lat', v.gps_lat, 'lon', v.gps_lon, 'acc', coalesce(v.gps_acc, 0)) end,
    'fotoUrl', coalesce(v.foto_url, ''), 'fotoCaminho', coalesce(v.foto_caminho, ''),
    'iso', coalesce(to_char(v.quando at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'), ''),
    'recebidoEm', to_char(v.recebido_em at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"')
  )
$$;

-- uma mensagem no formato do Apps Script
create or replace function rtm._msg_json(m rtm.mensagens) returns jsonb
language sql stable set search_path = '' as $$
  select jsonb_build_object(
    'id', m.id,
    'criadoEm', to_char(m.criado_em at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
    'data', to_char(m.criado_em at time zone 'America/Sao_Paulo', 'DD/MM/YYYY'),
    'titulo', coalesce(m.titulo, ''), 'texto', coalesce(m.texto, ''),
    'imagem', coalesce(m.imagem_url, ''), 'imagemCaminho', coalesce(m.imagem_caminho, ''),
    'dev', coalesce((select d.login from rtm.desenvolvedores d where d.id = m.para_desenvolvedor), 'todos'),
    'tipo', m.tipo,
    'ativarEm', coalesce(to_char(m.ativar_em at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'), ''),
    'expiraEm', coalesce(to_char(m.expira_em at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'), ''),
    'autor', coalesce(m.autor, ''))
$$;

-- A versao anterior da visita so e guardada quando o CONTEUDO mudou.
-- (No r01 o gatilho tambem disparava num reenvio identico, porque a hora
--  de recebimento muda a cada envio. Aqui ela deixa de contar.)
create or replace trigger guarda_anterior
  before update on rtm.visitas
  for each row
  when ((to_jsonb(old) - 'recebido_em') is distinct from (to_jsonb(new) - 'recebido_em'))
  execute function rtm._guarda_visita_anterior();

-- ============================================================================
-- 2. LOGIN E CONTA
-- ============================================================================

-- Chamado logo depois do login. No 1o acesso, liga a conta ao cadastro
-- pelo e-mail (dc1@band.com.br -> linha dc1). Diz se e desenvolvedor ou
-- coordenador e se ele ainda precisa criar a senha propria.
create or replace function rtm.quem_sou() returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_email text := rtm._email_logado();
  d rtm.desenvolvedores;
  c rtm.coordenadores;
begin
  if auth.uid() is null then raise exception 'Entre com seu usuario e senha.'; end if;

  select * into d from rtm.desenvolvedores where auth_id = auth.uid();
  if not found then
    select * into d from rtm.desenvolvedores where email = v_email;
    if found then
      if d.auth_id is not null then
        raise exception 'O cadastro % ja esta ligado a outra conta. Fale com o coordenador.', d.login;
      end if;
      update rtm.desenvolvedores set auth_id = auth.uid(), atualizado_em = now()
       where id = d.id returning * into d;
    end if;
  end if;
  if d.id is not null then
    if not d.ativo then
      raise exception 'Acesso desativado. Fale com o coordenador.';
    end if;
    return jsonb_build_object('ok', true, 'papel', 'desenvolvedor',
      'id', d.id, 'login', d.login, 'email', d.email, 'nome', d.nome, 'ordem', d.ordem,
      'precisaCriarSenha', not d.senha_propria);
  end if;

  select * into c from rtm.coordenadores where auth_id = auth.uid();
  if not found then
    select * into c from rtm.coordenadores where email = v_email and auth_id is null;
    if found then
      update rtm.coordenadores set auth_id = auth.uid() where id = c.id returning * into c;
    end if;
  end if;
  if c.id is not null and c.ativo then
    return jsonb_build_object('ok', true, 'papel', 'coordenador',
      'id', c.id, 'email', c.email, 'nome', c.nome, 'precisaCriarSenha', false);
  end if;

  raise exception 'Sem acesso ao RTM: esta conta nao e de um desenvolvedor nem de um coordenador.';
end $$;

-- O desenvolvedor sai da senha padrao e cria a dele.
-- So para desenvolvedor: a conta do coordenador e a admv.comercial, que
-- tambem e do merch, e nao deve ser trocada por aqui.
create or replace function rtm.trocar_minha_senha(p_nova text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_dev uuid := rtm._exige_dev();
  v_hash text;
begin
  if p_nova is null or length(p_nova) < 6 then
    raise exception 'A senha precisa ter pelo menos 6 caracteres.';
  end if;
  select u.encrypted_password into v_hash from auth.users u where u.id = auth.uid();
  if v_hash is not null and extensions.crypt(p_nova, v_hash) = v_hash then
    raise exception 'Escolha uma senha diferente da atual.';
  end if;
  update auth.users
     set encrypted_password = extensions.crypt(p_nova, extensions.gen_salt('bf')),
         updated_at = now()
   where id = auth.uid();
  update rtm.desenvolvedores set senha_propria = true, atualizado_em = now() where id = v_dev;
  return jsonb_build_object('ok', true);
end $$;

-- Teste de conexao, para o app e para o painel.
create or replace function rtm.diagnostico() returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_dev uuid := rtm._meu_dev();
  v_coord uuid := rtm._meu_coord();
  v_pub rtm.roteiros_publicados;
begin
  if v_dev is null and v_coord is null then
    raise exception 'Sem acesso ao RTM: esta conta nao e de um desenvolvedor nem de um coordenador.';
  end if;
  select * into v_pub from rtm.roteiros_publicados where em_uso;
  return jsonb_build_object('ok', true,
    'versao', (select valor from rtm.app_meta where chave = 'versao_schema'),
    'servidor', now(),
    'papel', case when v_dev is not null then 'desenvolvedor' else 'coordenador' end,
    'roteiroEmUso', v_pub.versao,
    'visitas', case when v_dev is not null
                    then (select count(*) from rtm.visitas where desenvolvedor_id = v_dev)
                    else (select count(*) from rtm.visitas) end);
end $$;

-- ============================================================================
-- 3. APP DO DESENVOLVEDOR
-- ============================================================================

-- Uma chamada so com tudo que o app precisa (como o "sync" do Apps Script).
-- Se o app ja tem a versao do roteiro em uso, o roteiro nao e reenviado.
-- O desenvolvedor recebe SO os clientes e os vizinhos dele.
create or replace function rtm.sincronizar(p_versao text default null, p_restaurar boolean default false)
returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_dev uuid := rtm._exige_dev();
  d rtm.desenvolvedores;
  v_pub rtm.roteiros_publicados;
  v_pos smallint;
  saida jsonb;
begin
  select * into d from rtm.desenvolvedores where id = v_dev;
  select * into v_pub from rtm.roteiros_publicados where em_uso;

  saida := jsonb_build_object('ok', true,
    'versao', (select valor from rtm.app_meta where chave = 'versao_schema'),
    'servidor', now(),
    'eu', jsonb_build_object('login', d.login, 'nome', d.nome, 'ordem', d.ordem));

  if v_pub.versao is null then
    saida := saida || jsonb_build_object('plano', null);
  elsif p_versao is not null and p_versao = v_pub.versao then
    saida := saida || jsonb_build_object('planoAtual', true, 'planoVersao', v_pub.versao);
  else
    select r.dev into v_pos from rtm.roteiro r
     where r.versao = v_pub.versao and r.desenvolvedor_id = v_dev limit 1;
    saida := saida || jsonb_build_object('plano', jsonb_build_object(
      'versao', v_pub.versao,
      'inicio', coalesce(to_char(v_pub.inicio, 'YYYY-MM-DD'), ''),
      'porDia', v_pub.por_dia,
      'devs', coalesce(to_jsonb(v_pub.devs), '[]'::jsonb),
      'meuDev', v_pos,
      'clientes', coalesce((
        select jsonb_agg(jsonb_build_object(
                 'cnpj', r.cnpj, 'nome', r.nome, 'bairro', r.bairro, 'cidade', r.cidade,
                 'lat', r.lat, 'lon', r.lon, 'tel', coalesce(r.tel, ''), 'cnae', r.cnae,
                 'rota', r.rota, 'sv', r.sv, 'gc', r.gc, 'consultor', r.consultor,
                 'prioridade', r.prioridade, 'precisao', r.precisao,
                 'dev', r.dev, 'dia', r.dia, 'seq', r.seq,
                 'data', coalesce(to_char(r.data, 'YYYY-MM-DD'), ''))
                 order by r.dia, r.seq)
          from rtm.roteiro r
         where r.versao = v_pub.versao and r.desenvolvedor_id = v_dev), '[]'::jsonb),
      'vizinhos', coalesce((
        select jsonb_object_agg(k, lista) from (
          select p.dev || '|' || p.dia as k,
                 jsonb_agg(jsonb_build_object('cod', p.cod, 'nome', p.nome, 'lat', p.lat,
                   'lon', p.lon, 'rota', coalesce(p.rota, ''), 'bairro', coalesce(p.bairro, ''),
                   'km', p.km) order by p.km) as lista
            from rtm.clientes_proximos p
           where p.versao = v_pub.versao and p.dev = v_pos
           group by p.dev, p.dia) x), '{}'::jsonb)));
  end if;

  saida := saida || jsonb_build_object('mensagens', coalesce((
    select jsonb_agg(rtm._msg_json(m) order by m.criado_em desc)
      from rtm.mensagens m
     where m.apagada_em is null
       and (m.para_desenvolvedor is null or m.para_desenvolvedor = v_dev)
       and (m.ativar_em is null or m.ativar_em <= now())
       and (m.expira_em is null or m.expira_em >= now())), '[]'::jsonb));

  if p_restaurar then
    saida := saida || jsonb_build_object(
      'visitas', coalesce((select jsonb_agg(rtm._visita_json(v, d.login) order by v.recebido_em desc)
                             from (select * from rtm.visitas where desenvolvedor_id = v_dev
                                    order by recebido_em desc limit 3000) v), '[]'::jsonb),
      'visitasTotal', (select count(*) from rtm.visitas where desenvolvedor_id = v_dev));
  end if;
  return saida;
end $$;

-- Recebe as visitas do app. Uma linha por CNPJ: se o PDV ja existe, a linha
-- e regravada. Campos que um reenvio incompleto nunca apaga (como no Apps
-- Script): foto, GPS, distancia, hora de inicio, duracao, e-mail, motivo,
-- esteve no local, reagendamento, SAC, protocolo e cadastro BAND.
-- Nada e recusado em silencio: o que nao entrou volta em "recusadas", e o
-- campo que nao deu para ler volta em "avisos".
create or replace function rtm.gravar_visitas(p_visitas jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_dev uuid := rtm._exige_dev();
  d rtm.desenvolvedores;
  v jsonb;
  v_cnpj text;
  v_dias smallint[];
  v_novo boolean;
  v_seg integer;
  n_novas int := 0;
  n_atual int := 0;
  recusadas jsonb := '[]'::jsonb;
  avisos jsonb := '[]'::jsonb;
  ruins text[];
  nomes_dia constant text[] := array['Segunda', U&'Ter\00e7a', 'Quarta', 'Quinta', 'Sexta',
                                     U&'S\00e1bado', 'Domingo'];
begin
  if p_visitas is null or jsonb_typeof(p_visitas) <> 'array' then
    raise exception 'Envio sem a lista de visitas.';
  end if;
  if jsonb_array_length(p_visitas) > 500 then
    raise exception 'Mande no maximo 500 visitas por envio (vieram %).', jsonb_array_length(p_visitas);
  end if;
  select * into d from rtm.desenvolvedores where id = v_dev;

  for v in select * from jsonb_array_elements(p_visitas) loop
    v_cnpj := rtm._cnpj(v ->> 'cnpj');
    if not rtm._cnpj_ok(v_cnpj) then
      recusadas := recusadas || jsonb_build_object('cnpj', coalesce(v ->> 'cnpj', ''),
                                  'motivo', 'CNPJ vazio ou invalido');
      continue;
    end if;

    -- campos preenchidos que nao deu para ler
    ruins := array[]::text[];
    if rtm._t(v, 'abre') is not null and rtm._hora(v ->> 'abre') is null then ruins := array_append(ruins, 'abre'); end if;
    if rtm._t(v, 'fecha') is not null and rtm._hora(v ->> 'fecha') is null then ruins := array_append(ruins, 'fecha'); end if;
    if rtm._t(v, 'inicioHora') is not null and rtm._hora(v ->> 'inicioHora') is null then ruins := array_append(ruins, 'inicioHora'); end if;
    if rtm._t(v, 'hora') is not null and rtm._hora(v ->> 'hora') is null then ruins := array_append(ruins, 'hora'); end if;
    if rtm._t(v, 'data') is not null and rtm._data(v ->> 'data') is null then ruins := array_append(ruins, 'data'); end if;
    if rtm._t(v, 'iso') is not null and rtm._momento(v ->> 'iso') is null then ruins := array_append(ruins, 'iso'); end if;
    if array_length(ruins, 1) > 0 then
      avisos := avisos || jsonb_build_object('cnpj', v_cnpj, 'campos', to_jsonb(ruins));
    end if;

    v_dias := case when jsonb_typeof(v -> 'dias') = 'array' then
                (select array_agg(x::smallint order by x::smallint)
                   from (select distinct x from jsonb_array_elements_text(v -> 'dias') x
                          where x ~ '^[0-6]$') y)
              end;
    v_seg := round(rtm._n(v ->> 'duracaoSeg'))::integer;

    insert into rtm.visitas as t (
      cnpj, desenvolvedor_id, dev, email,
      nome, existe, dias, dias_texto, abre, fecha, canal, cad_band, vende, fornec,
      interesse, sac, sac_protocolo, motivo, esteve_no_local, reagendado_para, tel, obs,
      rota, sv, consultor, bairro, cep, endereco, cnae, dia_roteiro, data_plan, dow_plan,
      data, inicio_hora, hora, duracao_min, duracao_seg, dow, no_prazo,
      lat_ref, lon_ref, gps_lat, gps_lon, gps_acc, dist,
      foto_url, foto_caminho, quando, recebido_em)
    values (
      v_cnpj, v_dev, coalesce(rtm._t(v, 'dev'), d.nome), coalesce(rtm._t(v, 'email'), d.email),
      rtm._t(v, 'nome'), rtm._t(v, 'existe'), v_dias,
      (select string_agg(nomes_dia[i + 1], ' ' order by i) from unnest(v_dias) i),
      rtm._hora(v ->> 'abre'), rtm._hora(v ->> 'fecha'), rtm._t(v, 'canal'), rtm._t(v, 'cadBand'),
      rtm._t(v, 'vende'), rtm._t(v, 'fornec'), rtm._t(v, 'interesse'), rtm._t(v, 'sac'),
      coalesce(rtm._t(v, 'sacProt'), rtm._t(v, 'sacProtocolo')),
      rtm._t(v, 'motivo'), rtm._t(v, 'esteveNoLocal'), round(rtm._n(v ->> 'reagendadoPara'))::smallint,
      rtm._t(v, 'tel'), rtm._t(v, 'obs'),
      rtm._t(v, 'rota'), rtm._t(v, 'sv'), rtm._t(v, 'consultor'), rtm._t(v, 'bairro'),
      rtm._t(v, 'cep'), rtm._t(v, 'endereco'), rtm._t(v, 'cnae'),
      round(rtm._n(v ->> 'diaRoteiro'))::smallint, rtm._t(v, 'dataPlan'), rtm._t(v, 'dowPlan'),
      rtm._data(v ->> 'data'), rtm._hora(v ->> 'inicioHora'), rtm._hora(v ->> 'hora'),
      coalesce(round(rtm._n(v ->> 'duracaoMin'))::integer, round(v_seg / 60.0)::integer),
      v_seg, rtm._t(v, 'dow'), (v ->> 'noPrazo') = 'true',
      rtm._n(v ->> 'latRef'), rtm._n(v ->> 'lonRef'),
      rtm._n(v -> 'gps' ->> 'lat'), rtm._n(v -> 'gps' ->> 'lon'), rtm._n(v -> 'gps' ->> 'acc'),
      rtm._n(v ->> 'dist'),
      case when rtm._t(v, 'fotoUrl') like 'http%' then rtm._t(v, 'fotoUrl') end,
      rtm._t(v, 'fotoCaminho'),
      rtm._momento(v ->> 'iso'), now())
    on conflict (cnpj) do update set
      desenvolvedor_id = excluded.desenvolvedor_id,
      dev = excluded.dev,
      email = coalesce(excluded.email, t.email),
      nome = excluded.nome, existe = excluded.existe, dias = excluded.dias,
      dias_texto = excluded.dias_texto, abre = excluded.abre, fecha = excluded.fecha,
      canal = excluded.canal,
      cad_band = coalesce(excluded.cad_band, t.cad_band),
      vende = excluded.vende, fornec = excluded.fornec, interesse = excluded.interesse,
      sac = coalesce(excluded.sac, t.sac),
      sac_protocolo = coalesce(excluded.sac_protocolo, t.sac_protocolo),
      motivo = coalesce(excluded.motivo, t.motivo),
      esteve_no_local = coalesce(excluded.esteve_no_local, t.esteve_no_local),
      reagendado_para = coalesce(excluded.reagendado_para, t.reagendado_para),
      tel = excluded.tel, obs = excluded.obs,
      rota = excluded.rota, sv = excluded.sv, consultor = excluded.consultor,
      bairro = excluded.bairro, cep = excluded.cep, endereco = excluded.endereco,
      cnae = excluded.cnae, dia_roteiro = excluded.dia_roteiro,
      data_plan = excluded.data_plan, dow_plan = excluded.dow_plan,
      data = excluded.data,
      inicio_hora = coalesce(excluded.inicio_hora, t.inicio_hora),
      hora = excluded.hora,
      duracao_min = coalesce(excluded.duracao_min, t.duracao_min),
      duracao_seg = coalesce(excluded.duracao_seg, t.duracao_seg),
      dow = excluded.dow, no_prazo = excluded.no_prazo,
      lat_ref = excluded.lat_ref, lon_ref = excluded.lon_ref,
      gps_lat = coalesce(excluded.gps_lat, t.gps_lat),
      gps_lon = coalesce(excluded.gps_lon, t.gps_lon),
      gps_acc = coalesce(excluded.gps_acc, t.gps_acc),
      dist = coalesce(excluded.dist, t.dist),
      foto_url = coalesce(excluded.foto_url, t.foto_url),
      foto_caminho = coalesce(excluded.foto_caminho, t.foto_caminho),
      quando = coalesce(excluded.quando, t.quando),
      recebido_em = now()
    returning (xmax = 0) into v_novo;

    if v_novo then n_novas := n_novas + 1; else n_atual := n_atual + 1; end if;
  end loop;

  return jsonb_build_object('ok', true, 'gravadas', n_novas, 'atualizadas', n_atual,
                            'recusadas', recusadas, 'avisos', avisos);
end $$;

-- O historico do desenvolvedor, do mais recente para o mais antigo.
create or replace function rtm.minhas_visitas(p_limite integer default 3000) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_dev uuid := rtm._exige_dev();
  v_login text := (select login from rtm.desenvolvedores where id = v_dev);
begin
  return jsonb_build_object('ok', true,
    'visitas', coalesce((select jsonb_agg(rtm._visita_json(v, v_login) order by v.recebido_em desc)
                           from (select * from rtm.visitas where desenvolvedor_id = v_dev
                                  order by recebido_em desc
                                  limit least(greatest(coalesce(p_limite, 3000), 1), 3000)) v),
                        '[]'::jsonb),
    'total', (select count(*) from rtm.visitas where desenvolvedor_id = v_dev));
end $$;

-- Recebeu / leu. Varios de uma vez. Mensagem que nao e para ele e ignorada
-- (e contada em "ignorados").
create or replace function rtm.registrar_recibos(p_ids text[], p_lido boolean default false)
returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_dev uuid := rtm._exige_dev();
  n int;
begin
  with validas as (
    select m.id from rtm.mensagens m
     where m.id = any(coalesce(p_ids, array[]::text[]))
       and m.apagada_em is null
       and (m.para_desenvolvedor is null or m.para_desenvolvedor = v_dev)
  ), gravou as (
    insert into rtm.mensagens_recebidas as r (msg_id, desenvolvedor_id, lido_em)
    select id, v_dev, case when p_lido then now() end from validas
    on conflict (msg_id, desenvolvedor_id) do update
      set lido_em = coalesce(r.lido_em, excluded.lido_em)
    returning 1
  )
  select count(*) into n from gravou;
  return jsonb_build_object('ok', true, 'recibos', n,
    'ignorados', coalesce(cardinality(p_ids), 0) - n);
end $$;

-- ============================================================================
-- 4. PAINEL DO COORDENADOR
-- ============================================================================

create or replace function rtm.desenvolvedores_lista() returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  perform rtm._exige_coord();
  return jsonb_build_object('ok', true, 'desenvolvedores', coalesce((
    select jsonb_agg(jsonb_build_object(
             'id', d.id, 'login', d.login, 'email', d.email, 'nome', d.nome,
             'ordem', d.ordem, 'ativo', d.ativo,
             'contaCriada', u.id is not null,
             'jaEntrou', d.auth_id is not null,
             'senhaPropria', d.senha_propria,
             'ultimoAcesso', u.last_sign_in_at) order by d.ordem)
      from rtm.desenvolvedores d
      left join auth.users u on u.id = coalesce(d.auth_id,
        (select x.id from auth.users x where lower(x.email) = d.email limit 1))), '[]'::jsonb));
end $$;

-- Muda o nome e/ou liga e desliga o acesso. Campo vazio = nao mexe.
create or replace function rtm.desenvolvedor_salvar(p_login text, p_nome text default null,
                                                    p_ativo boolean default null)
returns jsonb
language plpgsql security definer set search_path = '' as $$
declare d rtm.desenvolvedores;
begin
  perform rtm._exige_coord();
  update rtm.desenvolvedores
     set nome = coalesce(nullif(btrim(p_nome), ''), nome),
         ativo = coalesce(p_ativo, ativo),
         atualizado_em = now()
   where login = lower(btrim(p_login))
  returning * into d;
  if not found then raise exception 'Desenvolvedor % nao encontrado.', p_login; end if;
  return jsonb_build_object('ok', true, 'login', d.login, 'nome', d.nome, 'ativo', d.ativo);
end $$;

-- Esqueceu a senha: o coordenador volta a dele para a padrao. A senha
-- padrao e digitada no painel na hora; nao fica guardada em lugar nenhum.
create or replace function rtm.voltar_senha_padrao(p_login text, p_senha text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  d rtm.desenvolvedores;
  v_auth uuid;
begin
  perform rtm._exige_coord();
  if p_senha is null or length(p_senha) < 6 then
    raise exception 'A senha padrao precisa ter pelo menos 6 caracteres.';
  end if;
  select * into d from rtm.desenvolvedores where login = lower(btrim(p_login));
  if not found then raise exception 'Desenvolvedor % nao encontrado.', p_login; end if;
  v_auth := coalesce(d.auth_id, (select u.id from auth.users u where lower(u.email) = d.email limit 1));
  if v_auth is null then
    raise exception 'A conta % ainda nao foi criada no Supabase (Authentication > Users).', d.email;
  end if;
  update auth.users
     set encrypted_password = extensions.crypt(p_senha, extensions.gen_salt('bf')),
         updated_at = now()
   where id = v_auth;
  update rtm.desenvolvedores set senha_propria = false, atualizado_em = now() where id = d.id;
  return jsonb_build_object('ok', true, 'login', d.login);
end $$;

-- Publica um roteiro (como o "plano" do Apps Script), tudo ou nada.
-- O plano traz, alem do que ja trazia, a lista "logins" na mesma ordem de
-- "devs": logins[0] e o desenvolvedor da posicao 0, e assim por diante.
create or replace function rtm.publicar_roteiro(p_plano jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_coord uuid := rtm._exige_coord();
  v_versao text := rtm._t(p_plano, 'versao');
  v_ids uuid[] := array[]::uuid[];
  v_login text;
  v_id uuid;
  v_falta text;
  n_cli int;
  n_viz int := 0;
  k text;
  m text[];
begin
  if v_versao is null then raise exception 'Plano sem versao. Nada foi publicado.'; end if;
  if exists (select 1 from rtm.roteiros_publicados where versao = v_versao) then
    raise exception 'A versao % ja foi publicada. Nada foi publicado.', v_versao;
  end if;
  if jsonb_typeof(p_plano -> 'clientes') <> 'array' or jsonb_array_length(p_plano -> 'clientes') = 0 then
    raise exception 'Plano sem clientes. Nada foi publicado.';
  end if;
  if jsonb_typeof(p_plano -> 'logins') <> 'array' then
    raise exception 'Plano sem a lista de logins dos desenvolvedores. Nada foi publicado.';
  end if;

  for v_login in select lower(btrim(x)) from jsonb_array_elements_text(p_plano -> 'logins') x loop
    select id into v_id from rtm.desenvolvedores where login = v_login and ativo;
    if v_id is null then
      raise exception 'Desenvolvedor % nao encontrado ou desativado. Nada foi publicado.', v_login;
    end if;
    v_ids := v_ids || v_id;
  end loop;

  select string_agg(distinct coalesce(c ->> 'dev', '?'), ', ') into v_falta
    from jsonb_array_elements(p_plano -> 'clientes') c
   where coalesce(c ->> 'dev', '') !~ '^[0-9]+$'
      or (c ->> 'dev')::int + 1 > cardinality(v_ids);
  if v_falta is not null then
    raise exception 'Cliente com posicao de desenvolvedor sem login (%). Nada foi publicado.', v_falta;
  end if;

  select string_agg(coalesce(c ->> 'cnpj', '(vazio)'), ', ') into v_falta
    from (select c from jsonb_array_elements(p_plano -> 'clientes') c
           where not rtm._cnpj_ok(rtm._cnpj(c ->> 'cnpj'))
              or coalesce(c ->> 'dia', '') !~ '^[0-9]+$' limit 5) x;
  if v_falta is not null then
    raise exception 'Cliente com CNPJ ou dia invalido (primeiros: %). Nada foi publicado.', v_falta;
  end if;

  insert into rtm.roteiros_publicados (versao, publicado_por, escopo, inicio, por_dia, devs, em_uso)
  values (v_versao, v_coord, rtm._t(p_plano, 'escopo'), rtm._data(p_plano ->> 'inicio'),
          round(rtm._n(p_plano ->> 'porDia'))::smallint,
          case when jsonb_typeof(p_plano -> 'devs') = 'array'
               then array(select jsonb_array_elements_text(p_plano -> 'devs')) end,
          false);

  insert into rtm.roteiro (versao, desenvolvedor_id, dev, nome_dev, dia, data, seq, cnpj, nome,
                           bairro, cidade, lat, lon, tel, cnae, rota, sv, gc, consultor,
                           prioridade, precisao)
  select v_versao, v_ids[(c ->> 'dev')::int + 1], (c ->> 'dev')::smallint,
         coalesce(p_plano -> 'devs' ->> ((c ->> 'dev')::int),
                  'Desenvolvedor ' || ((c ->> 'dev')::int + 1)),
         (c ->> 'dia')::smallint, rtm._data(c ->> 'data'), round(rtm._n(c ->> 'seq'))::smallint,
         rtm._cnpj(c ->> 'cnpj'), rtm._t(c, 'nome'), rtm._t(c, 'bairro'), rtm._t(c, 'cidade'),
         rtm._n(c ->> 'lat'), rtm._n(c ->> 'lon'), rtm._t(c, 'tel'), rtm._t(c, 'cnae'),
         rtm._t(c, 'rota'), rtm._t(c, 'sv'), rtm._t(c, 'gc'), rtm._t(c, 'consultor'),
         round(rtm._n(c ->> 'prioridade'))::smallint, round(rtm._n(c ->> 'precisao'))::smallint
    from jsonb_array_elements(p_plano -> 'clientes') c;
  get diagnostics n_cli = row_count;

  -- vizinhos: { "dev|dia": [ {cod, nome, lat, lon, rota, bairro, km}, ... ] }
  if jsonb_typeof(p_plano -> 'vizinhos') = 'object' then
    for k in select jsonb_object_keys(p_plano -> 'vizinhos') loop
      m := regexp_match(k, '^([0-9]+)\|([0-9]+)$');
      if m is null then
        raise exception 'Chave de vizinhos invalida (%). Nada foi publicado.', k;
      end if;
      insert into rtm.clientes_proximos (versao, dev, dia, cod, nome, lat, lon, rota, bairro, km)
      select v_versao, m[1]::smallint, m[2]::smallint, x ->> 'cod', rtm._t(x, 'nome'),
             rtm._n(x ->> 'lat'), rtm._n(x ->> 'lon'), rtm._t(x, 'rota'), rtm._t(x, 'bairro'),
             rtm._n(x ->> 'km')
        from jsonb_array_elements(p_plano -> 'vizinhos' -> k) x
       where rtm._t(x, 'cod') is not null;
      n_viz := n_viz + (select count(*) from jsonb_array_elements(p_plano -> 'vizinhos' -> k) x
                         where rtm._t(x, 'cod') is not null);
    end loop;
  end if;

  update rtm.roteiros_publicados set clientes = n_cli, vizinhos = n_viz where versao = v_versao;
  update rtm.roteiros_publicados set em_uso = false where em_uso;
  update rtm.roteiros_publicados set em_uso = true where versao = v_versao;

  return jsonb_build_object('ok', true, 'versao', v_versao, 'clientes', n_cli, 'vizinhos', n_viz);
end $$;

-- Historico das publicacoes, da mais nova para a mais antiga.
create or replace function rtm.roteiros() returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  perform rtm._exige_coord();
  return jsonb_build_object('ok', true, 'roteiros', coalesce((
    select jsonb_agg(jsonb_build_object(
             'versao', p.versao,
             'publicadoEm', p.publicado_em,
             'publicadoPor', coalesce(c.nome, ''),
             'escopo', coalesce(p.escopo, ''),
             'inicio', coalesce(to_char(p.inicio, 'YYYY-MM-DD'), ''),
             'porDia', p.por_dia,
             'devs', coalesce(to_jsonb(p.devs), '[]'::jsonb),
             'clientes', p.clientes, 'vizinhos', p.vizinhos,
             'emUso', p.em_uso) order by p.publicado_em desc)
      from rtm.roteiros_publicados p
      left join rtm.coordenadores c on c.id = p.publicado_por), '[]'::jsonb));
end $$;

-- O roteiro inteiro (todos os desenvolvedores). Sem versao = o que esta em uso.
create or replace function rtm.roteiro_completo(p_versao text default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_pub rtm.roteiros_publicados;
begin
  perform rtm._exige_coord();
  if p_versao is null then
    select * into v_pub from rtm.roteiros_publicados where em_uso;
  else
    select * into v_pub from rtm.roteiros_publicados where versao = p_versao;
  end if;
  if v_pub.versao is null then return jsonb_build_object('ok', true, 'plano', null); end if;
  return jsonb_build_object('ok', true, 'plano', jsonb_build_object(
    'versao', v_pub.versao,
    'inicio', coalesce(to_char(v_pub.inicio, 'YYYY-MM-DD'), ''),
    'porDia', v_pub.por_dia,
    'devs', coalesce(to_jsonb(v_pub.devs), '[]'::jsonb),
    'logins', coalesce((select jsonb_agg(l order by pos) from (
                 select distinct r.dev as pos, d.login as l from rtm.roteiro r
                   join rtm.desenvolvedores d on d.id = r.desenvolvedor_id
                  where r.versao = v_pub.versao) x), '[]'::jsonb),
    'emUso', v_pub.em_uso,
    'clientes', coalesce((
      select jsonb_agg(jsonb_build_object(
               'cnpj', r.cnpj, 'nome', r.nome, 'bairro', r.bairro, 'cidade', r.cidade,
               'lat', r.lat, 'lon', r.lon, 'tel', coalesce(r.tel, ''), 'cnae', r.cnae,
               'rota', r.rota, 'sv', r.sv, 'gc', r.gc, 'consultor', r.consultor,
               'prioridade', r.prioridade, 'precisao', r.precisao,
               'dev', r.dev, 'dia', r.dia, 'seq', r.seq,
               'data', coalesce(to_char(r.data, 'YYYY-MM-DD'), ''))
               order by r.dev, r.dia, r.seq)
        from rtm.roteiro r where r.versao = v_pub.versao), '[]'::jsonb),
    'vizinhos', coalesce((
      select jsonb_object_agg(k, lista) from (
        select p.dev || '|' || p.dia as k,
               jsonb_agg(jsonb_build_object('cod', p.cod, 'nome', p.nome, 'lat', p.lat,
                 'lon', p.lon, 'rota', coalesce(p.rota, ''), 'bairro', coalesce(p.bairro, ''),
                 'km', p.km) order by p.km) as lista
          from rtm.clientes_proximos p where p.versao = v_pub.versao
         group by p.dev, p.dia) x), '{}'::jsonb)));
end $$;

-- Todas as visitas, para o painel, em PAGINAS (padrao 5.000 por chamada,
-- para nunca chegar perto do limite de 8 segundos do Supabase).
-- Primeira chamada: sem parametros (ou so com p_desde, para "o que chegou
-- depois de"). Se a resposta vier com "temMais": true, chame de novo
-- passando p_desde = proximoDesde e p_cnpj = proximoCnpj, ate vir false.
-- Varias visitas podem ter a mesma hora de recebimento (um lote inteiro
-- chega junto), por isso a pagina continua pelo par hora + CNPJ.
create or replace function rtm.visitas_todas(p_desde timestamptz default null,
                                             p_cnpj text default null,
                                             p_limite integer default 5000) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_lim int := least(greatest(coalesce(p_limite, 5000), 1), 5000);
  v_lista jsonb;
  v_n int;
  v_ult_em timestamptz;
  v_ult_cnpj text;
begin
  perform rtm._exige_coord();
  select coalesce(jsonb_agg(rtm._visita_json(v, d.login) order by v.recebido_em, v.cnpj), '[]'::jsonb),
         count(*), max(v.recebido_em)
    into v_lista, v_n, v_ult_em
    from (select * from rtm.visitas x
           where p_desde is null
              or (x.recebido_em, x.cnpj) > (p_desde, coalesce(p_cnpj, ''))
           order by x.recebido_em, x.cnpj
           limit v_lim) v
    left join rtm.desenvolvedores d on d.id = v.desenvolvedor_id;
  if v_n > 0 then
    v_ult_cnpj := v_lista -> (v_n - 1) ->> 'cnpj';
  end if;
  return jsonb_build_object('ok', true,
    'visitas', v_lista,
    'total', v_n,
    'temMais', v_n = v_lim,
    'proximoDesde', v_ult_em,
    'proximoCnpj', v_ult_cnpj,
    'atualizadoEm', now());
end $$;

-- A leitura em paginas anda por este indice.
create index if not exists visitas_recebido_cnpj on rtm.visitas (recebido_em, cnpj);

-- Cria uma mensagem. "dev" vazio ou "todos" = todos; ou o login (dc1),
-- ou o nome do desenvolvedor como aparece no painel.
create or replace function rtm.mensagem_gravar(p_msg jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_coord uuid := rtm._exige_coord();
  v_dest text := rtm._t(p_msg, 'dev');
  v_para uuid;
  v_id text;
begin
  if rtm._t(p_msg, 'titulo') is null and rtm._t(p_msg, 'texto') is null then
    raise exception 'Mensagem vazia: escreva um titulo ou um texto.';
  end if;
  if v_dest is not null and lower(v_dest) <> 'todos' then
    select id into v_para from rtm.desenvolvedores
     where login = lower(v_dest) or lower(nome) = lower(v_dest)
     order by (login = lower(v_dest)) desc limit 1;
    if v_para is null then
      raise exception 'Destino % nao encontrado. Nada foi gravado.', v_dest;
    end if;
  end if;
  if rtm._t(p_msg, 'ativarEm') is not null and rtm._momento(p_msg ->> 'ativarEm') is null then
    raise exception 'Data de inicio da mensagem invalida (%).', p_msg ->> 'ativarEm';
  end if;
  if rtm._t(p_msg, 'expiraEm') is not null and rtm._momento(p_msg ->> 'expiraEm') is null then
    raise exception 'Data de fim da mensagem invalida (%).', p_msg ->> 'expiraEm';
  end if;

  insert into rtm.mensagens (titulo, texto, imagem_url, imagem_caminho, para_desenvolvedor, dev,
                             tipo, ativar_em, expira_em, autor, criado_por)
  values (rtm._t(p_msg, 'titulo'), rtm._t(p_msg, 'texto'),
          case when rtm._t(p_msg, 'imagem') like 'http%' then rtm._t(p_msg, 'imagem') end,
          rtm._t(p_msg, 'imagemCaminho'), v_para, coalesce(v_dest, 'todos'),
          coalesce(rtm._t(p_msg, 'tipo'), 'aviso'),
          rtm._momento(p_msg ->> 'ativarEm'), rtm._momento(p_msg ->> 'expiraEm'),
          coalesce(rtm._t(p_msg, 'autor'), (select nome from rtm.coordenadores where id = v_coord)),
          v_coord)
  returning id into v_id;
  return jsonb_build_object('ok', true, 'id', v_id);
end $$;

-- Apagar no painel = esconder. O historico e os recibos ficam no banco.
create or replace function rtm.mensagem_apagar(p_id text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare n int;
begin
  perform rtm._exige_coord();
  update rtm.mensagens set apagada_em = now() where id = p_id and apagada_em is null;
  get diagnostics n = row_count;
  return jsonb_build_object('ok', true, 'apagadas', n);
end $$;

-- Todas as mensagens visiveis, com quantos receberam e quantos leram.
create or replace function rtm.mensagens_painel() returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  perform rtm._exige_coord();
  return jsonb_build_object('ok', true, 'mensagens', coalesce((
    select jsonb_agg(rtm._msg_json(m) || jsonb_build_object(
             'recebeu', (select count(*) from rtm.mensagens_recebidas r where r.msg_id = m.id),
             'leu', (select count(*) from rtm.mensagens_recebidas r
                      where r.msg_id = m.id and r.lido_em is not null))
             order by m.criado_em desc)
      from rtm.mensagens m where m.apagada_em is null), '[]'::jsonb));
end $$;

-- ============================================================================
-- 5. QUEM PODE CHAMAR O QUE
--   Ninguem chama nada, exceto as funcoes publicas abaixo, e so logado.
--   (Sem login, o "anon" nao chega nem a pasta rtm.)
-- ============================================================================
revoke all on schema rtm from public, anon;
grant usage on schema rtm to authenticated;
revoke all on all tables    in schema rtm from public, anon, authenticated;
revoke all on all sequences in schema rtm from public, anon, authenticated;
revoke execute on all functions in schema rtm from public, anon, authenticated;

grant execute on function
  rtm.quem_sou(), rtm.trocar_minha_senha(text), rtm.diagnostico(),
  rtm.sincronizar(text, boolean), rtm.gravar_visitas(jsonb), rtm.minhas_visitas(integer),
  rtm.registrar_recibos(text[], boolean),
  rtm.desenvolvedores_lista(), rtm.desenvolvedor_salvar(text, text, boolean),
  rtm.voltar_senha_padrao(text, text),
  rtm.publicar_roteiro(jsonb), rtm.roteiros(), rtm.roteiro_completo(text),
  rtm.visitas_todas(timestamptz, text, integer),
  rtm.mensagem_gravar(jsonb), rtm.mensagem_apagar(text), rtm.mensagens_painel()
to authenticated;

update rtm.app_meta set valor = 'r02', ajustado_em = now() where chave = 'versao_schema';

commit;

-- ============================================================================
-- CONFERENCIA (o Supabase mostra so este resultado)
-- Esperado: 10 tabelas "fechada"; 17 funcoes liberadas para quem esta logado;
-- nenhuma funcao liberada sem login; contas dc1..dc3 "criada"; versao r02.
-- ============================================================================
select item, resultado from (
  select 1 as o, 'tabelas do rtm fechadas' as item,
         (select count(*) filter (where c.relrowsecurity
                   and not has_table_privilege('authenticated', c.oid, 'select')
                   and not has_table_privilege('anon', c.oid, 'select'))
                 || ' de ' || count(*)
            from pg_class c join pg_namespace n on n.oid = c.relnamespace
           where n.nspname = 'rtm' and c.relkind = 'r') as resultado
  union all
  select 2, 'funcoes liberadas para quem esta logado',
         (select count(*)::text from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'rtm' and has_function_privilege('authenticated', p.oid, 'execute'))
  union all
  select 3, 'funcoes liberadas sem login',
         (select count(*)::text from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'rtm' and has_function_privilege('anon', p.oid, 'execute'))
  union all
  select 4, 'conta ' || d.email,
         case when exists (select 1 from auth.users u where lower(u.email) = d.email)
              then 'criada' else 'ATENCAO: nao criada (Authentication > Users)' end
    from rtm.desenvolvedores d
  union all
  select 5, 'versao do esquema rtm', (select valor from rtm.app_meta where chave = 'versao_schema')
) x
order by o, item;
