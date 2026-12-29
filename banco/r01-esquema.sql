-- ============================================================================
-- RTM - DESENVOLVEDORES COMERCIAIS - r01 ESQUEMA
-- Rodar UMA VEZ no SQL Editor do Supabase do merch (SEU-PROJETO),
-- inteiro, de uma vez. Depois vem o r02-seguranca e o r03-fotos.
--
-- O QUE ESTE ARQUIVO FAZ
--   Cria a pasta (esquema) "rtm" e, dentro dela, as tabelas do sistema dos
--   desenvolvedores: quem sao eles, o coordenador, os roteiros publicados,
--   os clientes de cada roteiro, os clientes BAND proximos, as visitas, as
--   mensagens e quem recebeu e leu cada mensagem.
--
-- O QUE ESTE ARQUIVO NAO FAZ
--   Nao toca em nada do merch: nenhuma tabela, funcao, regra ou dado da
--   pasta "public" e alterado. Os arquivos do merch (05, 30) so mexem na
--   pasta "public", entao roda-los de novo tambem nao alcanca o "rtm".
--
-- AS TABELAS NASCEM FECHADAS
--   Todas com RLS ligado e sem nenhuma regra: ninguem le nem grava pela
--   internet ate o r02 abrir exatamente o que cada um pode ver. Pelo SQL
--   Editor continua tudo visivel (ali quem roda e o dono das tabelas).
--
-- DE ONDE VEM CADA COISA (aba da planilha -> tabela)
--   visitas               -> rtm.visitas (uma linha por PDV, pelo CNPJ,
--                            como hoje) + rtm.visitas_anteriores (o que
--                            existia antes de cada regravacao: na planilha
--                            isso se perdia)
--   roteiro               -> rtm.roteiro (cada publicacao fica guardada pela
--                            versao; o app le so a que esta em uso)
--   roteiros_publicados   -> rtm.roteiros_publicados
--   clientes_proximos     -> rtm.clientes_proximos (tambem pela versao)
--   mensagens             -> rtm.mensagens (apagar = esconder, o historico fica)
--   mensagens_recebidas   -> rtm.mensagens_recebidas
--   (novas)               -> rtm.desenvolvedores, rtm.coordenadores, rtm.app_meta
--
-- Os nomes das colunas seguem os da planilha, em minusculas e com "_"
-- (cadBand -> cad_band, sacProtocolo -> sac_protocolo). Tudo e lido e
-- gravado pelo NOME da coluna, nunca pela posicao.
-- ============================================================================

-- ----------------------------------------------------------------------------
-- TRAVA: se o esquema rtm ja foi criado, para aqui e nao altera nada.
-- ----------------------------------------------------------------------------
do $$
begin
  if to_regclass('rtm.desenvolvedores') is not null then
    raise exception 'PARE AQUI: o r01 ja foi rodado (a tabela rtm.desenvolvedores existe). Nada foi alterado.';
  end if;
end $$;

begin;

create schema rtm;
comment on schema rtm is 'Sistema dos desenvolvedores comerciais (RTM). Separado do merch, que fica em public.';

-- ============================ VERSAO ============================
create table rtm.app_meta (
  chave       text primary key,
  valor       text not null,
  ajustado_em timestamptz not null default now()
);
insert into rtm.app_meta (chave, valor) values ('versao_schema', 'r01');

-- ============================ PESSOAS ============================
-- Os desenvolvedores sao mantidos no painel do RTM (nome, ativo, senha
-- de volta para a padrao). Nao vem do portal e nenhuma carga mexe aqui.
create table rtm.desenvolvedores (
  id            uuid primary key default gen_random_uuid(),
  login         text not null unique check (login ~ '^[a-z0-9._-]+$'),   -- dc1
  email         text not null unique check (email = lower(email)),       -- dc1@band.com.br
  nome          text not null check (btrim(nome) <> ''),
  ordem         smallint not null unique,      -- 1, 2, 3: o "Desenvolvedor 1" do sistema antigo
  ativo         boolean not null default true,
  auth_id       uuid unique references auth.users(id) on delete set null,  -- ligado no 1o acesso (r02)
  senha_propria boolean not null default false, -- vira true quando ele cria a senha dele
  criado_em     timestamptz not null default now(),
  atualizado_em timestamptz not null default now()
);

insert into rtm.desenvolvedores (login, email, nome, ordem) values
  ('dc1', 'dc1@band.com.br', 'Desenvolvedor 1', 1),
  ('dc2', 'dc2@band.com.br', 'Desenvolvedor 2', 2),
  ('dc3', 'dc3@band.com.br', 'Desenvolvedor 3', 3);

-- Quem usa o painel do RTM. Comeca com a conta admv.comercial do merch
-- ligada pelo e-mail se ela ja existir no Supabase.
create table rtm.coordenadores (
  id        uuid primary key default gen_random_uuid(),
  email     text not null unique check (email = lower(email)),
  nome      text not null,
  auth_id   uuid unique references auth.users(id) on delete set null,
  ativo     boolean not null default true,
  criado_em timestamptz not null default now()
);

insert into rtm.coordenadores (email, nome, auth_id)
select 'coordenador@exemplo.com', 'Nome do Coordenador',
       (select u.id from auth.users u where lower(u.email) = 'coordenador@exemplo.com' limit 1);

-- ============================ ROTEIROS ============================
-- Cada publicacao do painel ganha uma linha. So uma fica em uso.
create table rtm.roteiros_publicados (
  versao        text primary key,
  publicado_em  timestamptz not null default now(),
  publicado_por uuid references rtm.coordenadores(id),   -- vazio nos importados da planilha
  escopo        text,
  inicio        date,
  por_dia       smallint,
  devs          text[],                -- nomes na ordem do roteiro (posicao 0, 1, 2)
  clientes      integer not null default 0,
  vizinhos      integer not null default 0,
  em_uso        boolean not null default false,
  observacao    text
);
create unique index roteiros_um_em_uso on rtm.roteiros_publicados (em_uso) where em_uso;

-- Os clientes de cada publicacao. Na planilha a aba era substituida; aqui
-- cada versao fica guardada e o app pede so a que esta em uso.
create table rtm.roteiro (
  id               bigint generated always as identity primary key,
  versao           text not null references rtm.roteiros_publicados(versao) on delete cascade,
  desenvolvedor_id uuid references rtm.desenvolvedores(id),
  dev              smallint not null,  -- posicao no roteiro (0, 1, 2), como o app usa hoje
  nome_dev         text,
  dia              smallint not null,  -- 1, 2, 3... (dia util do roteiro)
  data             date,
  seq              smallint,
  cnpj             text not null check (cnpj ~ '^[0-9]+$'),
  nome             text,
  bairro           text,
  cidade           text,
  lat              double precision check (lat between -90 and 90),
  lon              double precision check (lon between -180 and 180),
  tel              text,
  cnae             text,
  rota             text,
  sv               text,
  gc               text,
  consultor        text,
  prioridade       smallint,
  precisao         smallint
);
create index on rtm.roteiro (versao, dev, dia, seq);
create index on rtm.roteiro (versao, desenvolvedor_id);
create index on rtm.roteiro (cnpj);

-- Clientes BAND ativos a ate 1 km do trabalho de cada dia, por publicacao.
create table rtm.clientes_proximos (
  id     bigint generated always as identity primary key,
  versao text not null references rtm.roteiros_publicados(versao) on delete cascade,
  dev    smallint not null,
  dia    smallint not null,
  cod    text not null,
  nome   text,
  lat    double precision check (lat between -90 and 90),
  lon    double precision check (lon between -180 and 180),
  rota   text,
  bairro text,
  km     numeric(8,3)
);
create index on rtm.clientes_proximos (versao, dev, dia);

-- ============================ VISITAS ============================
-- Uma linha por PDV (CNPJ), como na planilha: voltar ao PDV regrava a linha.
-- O que havia antes vai para rtm.visitas_anteriores (gatilho abaixo).
create table rtm.visitas (
  id               uuid primary key default gen_random_uuid(),
  cnpj             text not null unique check (cnpj ~ '^[0-9]+$'),
  desenvolvedor_id uuid references rtm.desenvolvedores(id),  -- vazio so em importado sem dono
  dev              text,        -- nome que o app mandou (historico)
  email            text,        -- e-mail que o app mandou (historico)
  -- o formulario
  nome             text,
  existe           text,        -- inclui 'Visita cancelada'
  dias             smallint[],  -- 0 = segunda ... 6 = domingo
  dias_texto       text,
  abre             time,
  fecha            time,
  canal            text,
  cad_band         text,
  vende            text,
  fornec           text,
  interesse        text,
  sac              text,
  sac_protocolo    text,
  motivo           text,
  esteve_no_local  text,
  reagendado_para  smallint,
  tel              text,
  obs              text,
  -- de onde o PDV veio no roteiro
  rota             text,
  sv               text,
  consultor        text,
  bairro           text,
  cep              text,
  endereco         text,
  cnae             text,
  dia_roteiro      smallint,
  data_plan        text,        -- dd/mm, como o app manda
  dow_plan         text,
  -- quando e onde
  data             date,        -- dia da visita no aparelho
  inicio_hora      time,
  hora             time,
  duracao_min      integer check (duracao_min >= 0),
  duracao_seg      integer check (duracao_seg >= 0),
  dow              text,
  no_prazo         boolean,
  lat_ref          double precision check (lat_ref between -90 and 90),
  lon_ref          double precision check (lon_ref between -180 and 180),
  gps_lat          double precision check (gps_lat between -90 and 90),
  gps_lon          double precision check (gps_lon between -180 and 180),
  gps_acc          real check (gps_acc >= 0),
  dist             numeric(10,3),   -- km entre o GPS e o endereco do PDV
  -- foto
  foto_url         text,        -- link antigo do Drive (importado)
  foto_caminho     text,        -- caminho no Storage (r03)
  -- controle
  quando           timestamptz, -- momento do registro no aparelho (o "iso" da planilha)
  criado_em        timestamptz not null default now(),
  recebido_em      timestamptz not null default now()  -- muda a cada regravacao; o painel le "desde"
);
create index on rtm.visitas (desenvolvedor_id, data desc);
create index on rtm.visitas (recebido_em);
create index on rtm.visitas (data);

create table rtm.visitas_anteriores (
  id             bigint generated always as identity primary key,
  visita_id      uuid not null,
  cnpj           text not null,
  substituida_em timestamptz not null default now(),
  linha          jsonb not null   -- a linha inteira como estava antes
);
create index on rtm.visitas_anteriores (cnpj, substituida_em desc);

-- Guarda a versao anterior so quando algo mudou de verdade.
-- SECURITY DEFINER: quem grava a visita pelo app nao tem acesso a esta
-- tabela, e o gatilho precisa conseguir escrever nela mesmo assim.
create function rtm._guarda_visita_anterior() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  insert into rtm.visitas_anteriores (visita_id, cnpj, linha)
  values (old.id, old.cnpj, to_jsonb(old));
  return new;
end $$;

create trigger guarda_anterior
  before update on rtm.visitas
  for each row
  when (old.* is distinct from new.*)
  execute function rtm._guarda_visita_anterior();

-- ============================ MENSAGENS ============================
create table rtm.mensagens (
  id                 text primary key default
                       ('msg' || floor(extract(epoch from clock_timestamp()) * 1000)::bigint
                        || '_' || substr(md5(random()::text), 1, 5)),
  criado_em          timestamptz not null default now(),
  titulo             text,
  texto              text,
  imagem_url         text,      -- link antigo do Drive (importado)
  imagem_caminho     text,      -- caminho no Storage (r03)
  para_desenvolvedor uuid references rtm.desenvolvedores(id),  -- vazio = todos
  dev                text,      -- destino como estava na planilha ('todos' ou nome)
  tipo               text not null default 'aviso',
  ativar_em          timestamptz,
  expira_em          timestamptz,
  autor              text,
  criado_por         uuid references rtm.coordenadores(id),
  apagada_em         timestamptz,   -- apagar no painel = esconder; o historico fica
  check (coalesce(btrim(titulo), '') <> '' or coalesce(btrim(texto), '') <> '')
);
create index on rtm.mensagens (criado_em desc);

create table rtm.mensagens_recebidas (
  msg_id           text not null references rtm.mensagens(id) on delete cascade,
  desenvolvedor_id uuid not null references rtm.desenvolvedores(id),
  recebido_em      timestamptz not null default now(),
  lido_em          timestamptz,
  primary key (msg_id, desenvolvedor_id)
);

-- ============================ TUDO FECHADO ATE O r02 ============================
do $$
declare t text;
begin
  for t in select tablename from pg_tables where schemaname = 'rtm' loop
    execute format('alter table rtm.%I enable row level security', t);
  end loop;
end $$;

revoke all on schema rtm from public, anon, authenticated;
revoke all on all tables    in schema rtm from public, anon, authenticated;
revoke all on all sequences in schema rtm from public, anon, authenticated;
revoke all on all functions in schema rtm from public, anon, authenticated;

commit;

-- ============================================================================
-- CONFERENCIA (o Supabase mostra so este resultado)
-- Esperado: 10 tabelas, todas com "fechada (RLS, sem regra)";
-- 3 desenvolvedores; coordenador "ligado"; nenhuma regra no rtm.
-- ============================================================================
select item, resultado from (
  select 1 as o, 'tabela rtm.' || c.relname as item,
         case when c.relrowsecurity and not exists
                (select 1 from pg_policies p where p.schemaname = 'rtm' and p.tablename = c.relname)
              then 'fechada (RLS, sem regra)' else 'ATENCAO: aberta' end as resultado
    from pg_class c join pg_namespace n on n.oid = c.relnamespace
   where n.nspname = 'rtm' and c.relkind = 'r'
  union all
  select 2, 'desenvolvedores cadastrados',
         (select count(*) || ' (' || string_agg(login, ', ' order by ordem) || ')' from rtm.desenvolvedores)
  union all
  select 3, 'coordenadora coordenador@exemplo.com',
         (select case when auth_id is not null then 'ligado a conta do Supabase'
                      else 'ATENCAO: conta coordenador@exemplo.com nao encontrada' end
            from rtm.coordenadores where email = 'coordenador@exemplo.com')
  union all
  select 4, 'gatilho das visitas anteriores',
         case when exists (select 1 from pg_trigger where tgname = 'guarda_anterior'
                             and tgrelid = 'rtm.visitas'::regclass)
              then 'instalado' else 'ATENCAO: faltando' end
  union all
  select 5, 'versao do esquema rtm', (select valor from rtm.app_meta where chave = 'versao_schema')
) x
order by o, item;
