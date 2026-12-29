-- ============================================================================
-- RTM - DESENVOLVEDORES COMERCIAIS - r08 CATEGORIAS, PERFIS E ESTRUTURA
-- (Portal de Desenvolvedores 2.0.0 e app Rota Dev 3.0.0)
-- Rodar no SQL Editor do Supabase do merch, inteiro, DEPOIS do r07.
-- Pode rodar de novo sem problema.
--
-- O QUE ESTE ARQUIVO FAZ
--   1. Cria as 5 categorias: Digital (DIG), SSD (DR), STILL (DS),
--      Novos Negocios (DN) e Cerveja (DC).
--   2. Cria as posicoes de cada equipe (rtm.vinculos): o codigo (DIG1, DR1...)
--      e quem esta nele. Posicao sem pessoa = vaga "a confirmar". A pessoa e
--      uma so, mesmo em mais de uma categoria: o login e dela.
--   3. Separa os coordenadores em dois perfis:
--        administrador geral   ve e mexe em tudo (os coordenadores de hoje)
--        responsavel           ve e mexe so na(s) categoria(s) dele
--   4. Cadastra as pessoas que ja estao definidas:
--                        responsavel: o administrador geral de hoje
--        Cerveja         DC1, DC2 e DC3 a confirmar
--      Os responsaveis de SSD, STILL, Novos Negocios e Cerveja sao definidos
--      depois, pelo portal (Estrutura organizacional), com o e-mail de cada um.
--   5. Poe a coluna categoria_id em roteiros, visitas, mensagens, pesquisas,
--      formularios e missoes (frentes). Cada categoria tem o seu roteiro em
--      uso, as suas missoes e as suas pesquisas.
--   6. Funcoes novas: estrutura, estrutura_salvar (so o administrador geral)
--      e os ajudantes _sou_admin, _cat_portal, _cat_escrita, _cat_app,
--      _pode_dev, _categorias_do_dev e _proximo_codigo.
--   7. 29 funcoes que ja existem passam a respeitar a categoria. 22 delas
--      ganham o parametro p_categoria (opcional: quem nao manda continua
--      funcionando, veja abaixo).
--
-- O MODULO ANTIGO FICA FORA
--   Nada e apagado. Os roteiros, visitas, mensagens, pesquisas, formularios e
--   missoes que ja existem ficam sem categoria: continuam guardados no banco,
--   mas nao aparecem no portal novo nem no app.
--   As contas dc1, dc2 e dc3 continuam existindo, sem posicao. Quando o
--   administrador preencher DC1, DC2 ou DC3 com o login dc1, dc2 ou dc3, a
--   conta antiga passa a ser da pessoa nova (o nome muda e o primeiro acesso
--   pede senha nova).
--   ATENCAO: quem entrar no app com dc1, dc2 ou dc3 antes disso recebe "voce
--   ainda nao esta em nenhuma categoria".
--
-- QUEM AINDA NAO FOI ATUALIZADO
--   App antigo (2.8.0), sem p_categoria: o banco usa a primeira categoria do
--   desenvolvedor. Para quem esta numa categoria so, nada muda.
--   Portal antigo (1.6.0): o administrador entra e ve tudo junto; para gravar
--   (publicar roteiro, missao, pesquisa, mensagem) o banco pede a categoria,
--   entao publique o portal novo logo depois de rodar este arquivo.
--
-- O QUE ESTE ARQUIVO NAO FAZ
--   Nao cria contas de acesso (e-mail e senha): as contas dos desenvolvedores
--   novos sao criadas pelo portal (Equipe > "Criar conta de acesso") ou em
--   Authentication > Users. Nao toca no merch (pasta "public") nem na
--   auditoria.
--
-- AUTOTESTE
--   Antes de terminar, o arquivo faz um ensaio: o administrador preenche uma
--   vaga e publica um roteiro numa categoria, um responsavel tenta ver outra
--   categoria (e e barrado), um desenvolvedor sincroniza e grava uma visita.
--   O ensaio e desfeito logo em seguida: nao sobra nenhuma linha dele. Se
--   alguma etapa falhar, o arquivo para com "PARE AQUI" e NADA e alterado.
--
-- DEPOIS DE RODAR
--   1. Rode de novo o t01 (ambiente de teste), se voce usa o portal de teste.
--   2. Publique o portal e o app novos (pasta codigo/).
--   3. No portal, em Estrutura organizacional, defina os responsaveis e
--      preencha as vagas. Em Equipe, crie a conta de acesso de quem ainda nao
--      tem.
--   O Band Auditoria manda um aviso "Banco rtm: mudou de r07 para r08". E
--   esperado.
-- ============================================================================

do $$
begin
  if to_regclass('rtm.app_meta') is null
     or not exists (select 1 from rtm.app_meta where chave = 'versao_schema' and valor in ('r07', 'r08')) then
    raise exception 'PARE AQUI: rode o r01 ate o r07 antes deste arquivo. Nada foi alterado.';
  end if;
  if to_regclass('rtm.frentes') is null or to_regclass('rtm.formularios') is null then
    raise exception 'PARE AQUI: falta o r07 (frentes e formularios). Nada foi alterado.';
  end if;
  if current_setting('server_version_num')::int < 150000 then
    raise exception 'PARE AQUI: este arquivo precisa do PostgreSQL 15 ou mais novo. Nada foi alterado.';
  end if;
end $$;

begin;

-- ============================================================================
-- 1. CATEGORIAS E POSICOES
-- ============================================================================
create table if not exists rtm.categorias (
  id             text primary key check (id ~ '^[a-z0-9_-]{2,20}$'),
  nome           text not null check (btrim(nome) <> ''),
  prefixo        text not null unique check (prefixo ~ '^[A-Z]{1,5}$'),
  cor            text not null default '#6B7280' check (cor ~ '^#[0-9A-Fa-f]{6}$'),
  ordem          smallint not null default 100,
  responsavel_id uuid references rtm.coordenadores(id) on delete set null,
  criado_em      timestamptz not null default now()
);

alter table rtm.coordenadores
  add column if not exists admin boolean not null default false,
  add column if not exists cargo text;

create table if not exists rtm.vinculos (
  id               uuid primary key default gen_random_uuid(),
  categoria_id     text not null references rtm.categorias(id),
  codigo           text not null check (codigo ~ '^[A-Z]{1,5}[0-9]{1,3}$'),
  desenvolvedor_id uuid references rtm.desenvolvedores(id),
  inicio           date,
  fim              date,
  criado_em        timestamptz not null default now(),
  check (fim is null or desenvolvedor_id is not null),
  check (fim is null or inicio is null or fim >= inicio)
);
-- um codigo em uso por categoria; uma posicao em uso por pessoa em cada categoria
create unique index if not exists vinculos_codigo_em_uso on rtm.vinculos (categoria_id, codigo) where fim is null;
create unique index if not exists vinculos_pessoa_na_categoria on rtm.vinculos (desenvolvedor_id, categoria_id)
  where fim is null and desenvolvedor_id is not null;
create index if not exists vinculos_desenvolvedor on rtm.vinculos (desenvolvedor_id) where fim is null;

alter table rtm.categorias enable row level security;
alter table rtm.vinculos enable row level security;

-- ============================================================================
-- 2. A CATEGORIA EM CADA COISA
-- ============================================================================
alter table rtm.roteiros_publicados add column if not exists categoria_id text references rtm.categorias(id);
alter table rtm.visitas             add column if not exists categoria_id text references rtm.categorias(id);
alter table rtm.mensagens           add column if not exists categoria_id text references rtm.categorias(id);
alter table rtm.pesquisas           add column if not exists categoria_id text references rtm.categorias(id);
alter table rtm.formularios         add column if not exists categoria_id text references rtm.categorias(id);
alter table rtm.frentes             add column if not exists categoria_id text references rtm.categorias(id);

create index if not exists roteiros_publicados_categoria on rtm.roteiros_publicados (categoria_id);
create index if not exists visitas_categoria_recebido on rtm.visitas (categoria_id, recebido_em, cnpj);
create index if not exists mensagens_categoria on rtm.mensagens (categoria_id);
create index if not exists pesquisas_categoria on rtm.pesquisas (categoria_id, status);

-- um roteiro em uso por categoria (antes: um so para todos)
drop index if exists rtm.roteiros_um_em_uso;
create unique index if not exists roteiros_um_em_uso_por_categoria
  on rtm.roteiros_publicados (coalesce(categoria_id, '')) where em_uso;

-- a mesma loja pode ser visitada por duas categorias (antes: uma linha por CNPJ)
alter table rtm.visitas drop constraint if exists visitas_cnpj_key;
do $$
begin
  if not exists (select 1 from pg_constraint where conname = 'visitas_categoria_cnpj_key') then
    alter table rtm.visitas add constraint visitas_categoria_cnpj_key unique nulls not distinct (categoria_id, cnpj);
  end if;
end $$;

-- cada categoria tem as suas missoes (a "prospeccao" existe em todas)
alter table rtm.frentes drop constraint if exists frentes_pkey;
do $$
begin
  if not exists (select 1 from pg_constraint where conname = 'frentes_categoria_id_key') then
    alter table rtm.frentes add constraint frentes_categoria_id_key unique nulls not distinct (categoria_id, id);
  end if;
end $$;

-- ============================================================================
-- 3. QUEM JA ESTA DEFINIDO
--   Os nomes vao com codigo de escape (U&'...') porque o arquivo e so ASCII.
-- ============================================================================
-- os coordenadores de hoje viram administradores gerais
update rtm.coordenadores set admin = true
 where ativo and not admin
   and not exists (select 1 from rtm.app_meta where chave = 'r08_admins');
insert into rtm.app_meta (chave, valor) values ('r08_admins', 'feito')
on conflict (chave) do nothing;

insert into rtm.categorias (id, nome, prefixo, cor, ordem) values
  ('digital', 'Digital', 'DIG', '#2563EB', 1),
  ('ssd', 'SSD', 'DR', '#EA580C', 2),
  ('still', 'STILL', 'DS', '#0D9488', 3),
  ('nn', U&'Novos Neg\00f3cios', 'DN', '#7C3AED', 4),
  ('cerveja', 'Cerveja', 'DC', '#CA8A04', 5)
on conflict (id) do nothing;

-- responsavel por Digital: o primeiro administrador geral
update rtm.categorias set responsavel_id =
       (select c.id from rtm.coordenadores c where c.ativo and c.admin order by c.criado_em limit 1)
 where id = 'digital' and responsavel_id is null;

-- os desenvolvedores novos (a conta de acesso e criada depois, pelo portal)
insert into rtm.desenvolvedores (login, email, nome, ordem)
select x.login, x.login || '@band.com.br', x.nome,
       (select coalesce(max(d.ordem), 0) from rtm.desenvolvedores d) + x.n
  from (values (0, null::text, null::text)) as x(n, login, nome)
 where x.login is not null and not exists (select 1 from rtm.desenvolvedores d where d.login = x.login or d.email = x.login || '@band.com.br');

-- as posicoes (so na primeira vez: depois, quem muda e a Estrutura organizacional do portal)
insert into rtm.vinculos (categoria_id, codigo, desenvolvedor_id, inicio)
select x.cat, x.cod, (select d.id from rtm.desenvolvedores d where d.login = x.login),
       case when x.login is not null then (now() at time zone 'America/Sao_Paulo')::date end
  from (values ('digital', 'DIG1', null::text), ('digital', 'DIG2', null),
               ('ssd', 'DR1', null), ('ssd', 'DR2', null),
               ('still', 'DS1', null), ('still', 'DS2', null),
               ('nn', 'DN1', null), ('nn', 'DN2', null), ('nn', 'DN3', null),
               ('cerveja', 'DC1', null), ('cerveja', 'DC2', null), ('cerveja', 'DC3', null)) as x(cat, cod, login)
 where not exists (select 1 from rtm.app_meta where chave = 'r08_posicoes');
insert into rtm.app_meta (chave, valor) values ('r08_posicoes', 'feito')
on conflict (chave) do nothing;

-- ============================================================================
-- 4. AJUDANTES (ninguem chama de fora)
-- ============================================================================
create or replace function rtm._sou_admin() returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from rtm.coordenadores c
                  where c.auth_id = auth.uid() and c.ativo and c.admin)
$$;

-- Categoria pedida pelo portal. Confere se quem chama pode ver e devolve o id,
-- ou 'todas' (a Visao geral, so do administrador geral).
-- Sem categoria (portal antigo): o administrador ve todas; o responsavel, a primeira dele.
create or replace function rtm._cat_portal(p_categoria text) returns text
language plpgsql stable security definer set search_path = '' as $$
declare
  v_coord uuid := rtm._exige_coord();
  v text := nullif(lower(btrim(coalesce(p_categoria, ''))), '');
begin
  if v is null or v = 'todas' then
    if rtm._sou_admin() then return 'todas'; end if;
    select k.id into v from rtm.categorias k where k.responsavel_id = v_coord order by k.ordem limit 1;
    if v is null then
      raise exception 'Esta conta ainda nao e responsavel por nenhuma categoria. Fale com o administrador geral.';
    end if;
    return v;
  end if;
  if not exists (select 1 from rtm.categorias k where k.id = v) then
    raise exception 'Categoria % nao existe.', v;
  end if;
  if not rtm._sou_admin() and not exists (select 1 from rtm.categorias k where k.id = v and k.responsavel_id = v_coord) then
    raise exception 'Sem acesso a categoria %.', v;
  end if;
  return v;
end $$;

-- Para gravar, a categoria e obrigatoria: a Visao geral e so para consultar.
create or replace function rtm._cat_escrita(p_categoria text) returns text
language plpgsql stable security definer set search_path = '' as $$
declare v text := rtm._cat_portal(p_categoria);
begin
  if v = 'todas' then
    raise exception 'Escolha uma categoria antes de gravar: a Visao geral e so para consultar.';
  end if;
  return v;
end $$;

-- Categoria do desenvolvedor no app. Sem categoria (app antigo): a primeira dele.
create or replace function rtm._cat_app(p_categoria text) returns text
language plpgsql stable security definer set search_path = '' as $$
declare
  v_dev uuid := rtm._exige_dev();
  v text := nullif(lower(btrim(coalesce(p_categoria, ''))), '');
begin
  if v is null then
    select l.categoria_id into v from rtm.vinculos l join rtm.categorias k on k.id = l.categoria_id
     where l.desenvolvedor_id = v_dev and l.fim is null order by k.ordem limit 1;
    if v is null then
      raise exception 'Voce ainda nao esta em nenhuma categoria. Fale com o responsavel pela sua equipe.';
    end if;
    return v;
  end if;
  if not exists (select 1 from rtm.vinculos l where l.desenvolvedor_id = v_dev and l.categoria_id = v and l.fim is null) then
    raise exception 'Voce nao esta mais na categoria %. Sincronize de novo.', v;
  end if;
  return v;
end $$;

-- O coordenador pode mexer neste desenvolvedor? Administrador: sempre.
-- Responsavel: se o desenvolvedor esta numa categoria dele.
create or replace function rtm._pode_dev(p_dev uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select rtm._sou_admin()
      or exists (select 1 from rtm.vinculos l join rtm.categorias k on k.id = l.categoria_id
                  where l.desenvolvedor_id = p_dev and l.fim is null and k.responsavel_id = rtm._meu_coord())
$$;

-- As categorias de um desenvolvedor, para o app (com o codigo e a cor)
create or replace function rtm._categorias_do_dev(p_dev uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', k.id, 'nome', k.nome, 'cor', k.cor, 'codigo', l.codigo)
                            order by k.ordem), '[]'::jsonb)
    from rtm.vinculos l join rtm.categorias k on k.id = l.categoria_id
   where l.desenvolvedor_id = p_dev and l.fim is null
$$;

-- O proximo codigo de uma categoria: DR2 -> DR3
create or replace function rtm._proximo_codigo(p_categoria text) returns text
language sql stable security definer set search_path = '' as $$
  select k.prefixo || (coalesce(max(substring(l.codigo from '[0-9]+$')::int), 0) + 1)
    from rtm.categorias k left join rtm.vinculos l on l.categoria_id = k.id
   where k.id = p_categoria
   group by k.prefixo
$$;

-- ============================================================================
-- 5. ESTRUTURA ORGANIZACIONAL
-- ============================================================================
-- Tudo o que a tela Estrutura organizacional mostra. Pessoas: "c:" e quem usa o
-- portal (coordenadores), "d:" e quem usa o app (desenvolvedores).
create or replace function rtm.estrutura() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform rtm._exige_coord();
  return jsonb_build_object('ok', true,
    'categorias', coalesce((select jsonb_agg(jsonb_build_object(
        'id', k.id, 'nome', k.nome, 'prefixo', k.prefixo, 'cor', k.cor, 'ordem', k.ordem,
        'responsavel', case when k.responsavel_id is not null then 'c:' || k.responsavel_id end) order by k.ordem)
      from rtm.categorias k), '[]'::jsonb),
    'pessoas', coalesce((select jsonb_agg(x order by x ->> 'nome') from (
        select jsonb_build_object('id', 'c:' || c.id, 'nome', c.nome, 'cargo', coalesce(c.cargo, ''),
                                  'email', c.email, 'admin', c.admin) as x
          from rtm.coordenadores c where c.ativo
        union all
        select jsonb_build_object('id', 'd:' || d.id, 'nome', d.nome, 'login', d.login, 'email', d.email,
                                  'ativo', d.ativo)
          from rtm.desenvolvedores d) p), '[]'::jsonb),
    'vinculos', coalesce((select jsonb_agg(jsonb_build_object(
        'id', l.id, 'categoria', l.categoria_id, 'codigo', l.codigo,
        'pessoa', case when l.desenvolvedor_id is not null then 'd:' || l.desenvolvedor_id end,
        'inicio', to_char(l.inicio, 'YYYY-MM-DD'), 'fim', to_char(l.fim, 'YYYY-MM-DD'))
        order by l.categoria_id, length(l.codigo), l.codigo, l.criado_em)
      from rtm.vinculos l), '[]'::jsonb));
end $$;

-- Muda a estrutura. So o administrador geral. Uma acao por chamada:
--   {tipo:'nova_posicao', categoria}
--   {tipo:'preencher', vinculo, pessoa:'d:...'}  ou  {..., nova:{nome, login}}
--   {tipo:'responsavel', categoria, pessoa:'c:...'}  ou  {..., nova:{nome, cargo, email}}
--   {tipo:'encerrar', vinculo}            a pessoa sai; a posicao volta a ser vaga
--   {tipo:'mover', vinculo, categoria, manter}   vai para uma vaga (ou posicao nova) da outra categoria
--   {tipo:'remover_posicao', vinculo}     so vaga sem pessoa
-- A conta de acesso (e-mail e senha) de quem e novo e criada pelo portal em seguida.
create or replace function rtm.estrutura_salvar(p_acao jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_tipo text := rtm._t(p_acao, 'tipo');
  v_pes text := rtm._t(p_acao, 'pessoa');
  v_nova jsonb := case when jsonb_typeof(p_acao -> 'nova') = 'object' then p_acao -> 'nova' end;
  v_hoje date := (now() at time zone 'America/Sao_Paulo')::date;
  l rtm.vinculos;
  v rtm.vinculos;
  k rtm.categorias;
  d rtm.desenvolvedores;
  v_coord uuid;
  v_login text;
  v_nome text;
  v_email text;
  extra jsonb := '{}'::jsonb;
begin
  perform rtm._exige_coord();
  if not rtm._sou_admin() then
    raise exception 'So o administrador geral muda a estrutura.';
  end if;
  if rtm._t(p_acao, 'vinculo') is not null then
    begin
      select * into l from rtm.vinculos where id = (p_acao ->> 'vinculo')::uuid and fim is null for update;
    exception when invalid_text_representation then
      raise exception 'Posicao invalida.';
    end;
    if l.id is null then
      raise exception 'Posicao nao encontrada: talvez alguem ja tenha mudado. Atualize a tela.';
    end if;
  end if;
  if rtm._t(p_acao, 'categoria') is not null then
    select * into k from rtm.categorias where id = rtm._t(p_acao, 'categoria') for update;
    if k.id is null then raise exception 'Categoria % nao encontrada.', rtm._t(p_acao, 'categoria'); end if;
  end if;
  if v_nova is not null then
    v_nome := left(btrim(regexp_replace(coalesce(v_nova ->> 'nome', ''), '\s+', ' ', 'g')), 80);
    if length(v_nome) < 3 then raise exception 'Escreva o nome completo (pelo menos 3 letras).'; end if;
  end if;

  if v_tipo = 'nova_posicao' then
    if k.id is null then raise exception 'Diga a categoria da posicao nova.'; end if;
    insert into rtm.vinculos (categoria_id, codigo) values (k.id, rtm._proximo_codigo(k.id));

  elsif v_tipo = 'preencher' then
    if l.id is null then raise exception 'Diga qual posicao preencher.'; end if;
    if v_pes is not null then
      if v_pes not like 'd:%' then
        raise exception 'Escolha um desenvolvedor: quem usa so o portal nao tem login do app.';
      end if;
      select * into d from rtm.desenvolvedores where id::text = substr(v_pes, 3);
      if d.id is null then raise exception 'Pessoa nao encontrada.'; end if;
      if not d.ativo then
        update rtm.desenvolvedores set ativo = true, atualizado_em = now() where id = d.id returning * into d;
      end if;
    elsif v_nova is not null then
      v_login := lower(btrim(coalesce(v_nova ->> 'login', '')));
      if v_login !~ '^[a-z0-9][a-z0-9._-]{1,29}$' then
        raise exception 'Login invalido. Use de 2 a 30 letras minusculas, numeros, ponto ou traco, sem espaco.';
      end if;
      select * into d from rtm.desenvolvedores where login = v_login or email = v_login || '@band.com.br';
      if d.id is not null then
        if exists (select 1 from rtm.vinculos x where x.desenvolvedor_id = d.id and x.fim is null) then
          raise exception 'O login % ja e de % (em outra posicao). Escolha outro login, ou escolha a pessoa ja cadastrada.', v_login, d.nome;
        end if;
        -- conta sem posicao (do modulo antigo, por exemplo): passa a ser da pessoa nova
        update rtm.desenvolvedores set nome = v_nome, ativo = true, senha_propria = false, atualizado_em = now()
         where id = d.id returning * into d;
        extra := jsonb_build_object('contaAntiga', true,
          'aviso', 'A conta ' || d.email || ' ja existia e agora e de ' || v_nome ||
                   '. Em Equipe, use "Voltar senha para a padrao" para dar a senha provisoria.');
      else
        insert into rtm.desenvolvedores (login, email, nome, ordem)
        values (v_login, v_login || '@band.com.br', v_nome,
                (select coalesce(max(x.ordem), 0) + 1 from rtm.desenvolvedores x))
        returning * into d;
      end if;
      extra := extra || jsonb_build_object('email', d.email,
        'contaCriada', exists (select 1 from auth.users u where lower(u.email) = d.email));
    else
      raise exception 'Escolha uma pessoa.';
    end if;
    if exists (select 1 from rtm.vinculos x where x.desenvolvedor_id = d.id and x.categoria_id = l.categoria_id
                                              and x.fim is null and x.id <> l.id) then
      raise exception '% ja tem uma posicao nesta categoria.', d.nome;
    end if;
    if l.desenvolvedor_id is null then
      update rtm.vinculos set desenvolvedor_id = d.id, inicio = v_hoje where id = l.id;
    elsif l.desenvolvedor_id <> d.id then
      update rtm.vinculos set fim = v_hoje where id = l.id;
      insert into rtm.vinculos (categoria_id, codigo, desenvolvedor_id, inicio)
      values (l.categoria_id, l.codigo, d.id, v_hoje);
    end if;

  elsif v_tipo = 'responsavel' then
    if k.id is null then raise exception 'Diga a categoria.'; end if;
    if v_pes is not null then
      if v_pes not like 'c:%' then
        raise exception 'Escolha uma pessoa que usa o portal. Para um desenvolvedor virar responsavel, cadastre como pessoa nova, com outro e-mail.';
      end if;
      select id into v_coord from rtm.coordenadores where id::text = substr(v_pes, 3) and ativo;
      if v_coord is null then raise exception 'Pessoa nao encontrada.'; end if;
    elsif v_nova is not null then
      v_email := lower(btrim(coalesce(v_nova ->> 'email', '')));
      if v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then raise exception 'E-mail invalido (%).', v_email; end if;
      if exists (select 1 from rtm.desenvolvedores x where x.email = v_email) then
        raise exception 'O e-mail % ja e de um desenvolvedor (login do app). Use outro e-mail para o portal.', v_email;
      end if;
      select id into v_coord from rtm.coordenadores where email = v_email;
      if v_coord is null then
        insert into rtm.coordenadores (email, nome, cargo)
        values (v_email, v_nome, left(nullif(btrim(coalesce(v_nova ->> 'cargo', '')), ''), 60))
        returning id into v_coord;
      else
        update rtm.coordenadores set nome = v_nome, ativo = true,
               cargo = coalesce(left(nullif(btrim(coalesce(v_nova ->> 'cargo', '')), ''), 60), cargo)
         where id = v_coord;
      end if;
      extra := jsonb_build_object('email', v_email,
        'contaCriada', exists (select 1 from auth.users u where lower(u.email) = v_email));
    else
      raise exception 'Escolha uma pessoa.';
    end if;
    update rtm.categorias set responsavel_id = v_coord where id = k.id;

  elsif v_tipo = 'encerrar' then
    if l.id is null or l.desenvolvedor_id is null then raise exception 'Esta posicao ja esta vaga.'; end if;
    update rtm.vinculos set fim = v_hoje where id = l.id;
    insert into rtm.vinculos (categoria_id, codigo) values (l.categoria_id, l.codigo);

  elsif v_tipo = 'mover' then
    if l.id is null or l.desenvolvedor_id is null then raise exception 'Esta posicao esta vaga: nao ha quem mover.'; end if;
    if k.id is null or k.id = l.categoria_id then raise exception 'Escolha a outra categoria.'; end if;
    if exists (select 1 from rtm.vinculos x where x.desenvolvedor_id = l.desenvolvedor_id
                                              and x.categoria_id = k.id and x.fim is null) then
      raise exception 'Esta pessoa ja esta em %.', k.nome;
    end if;
    select * into v from rtm.vinculos
     where categoria_id = k.id and fim is null and desenvolvedor_id is null
     order by length(codigo), codigo limit 1 for update;
    if v.id is not null then
      update rtm.vinculos set desenvolvedor_id = l.desenvolvedor_id, inicio = v_hoje where id = v.id;
    else
      insert into rtm.vinculos (categoria_id, codigo, desenvolvedor_id, inicio)
      values (k.id, rtm._proximo_codigo(k.id), l.desenvolvedor_id, v_hoje);
    end if;
    if not coalesce((p_acao ->> 'manter') = 'true', false) then
      update rtm.vinculos set fim = v_hoje where id = l.id;
      insert into rtm.vinculos (categoria_id, codigo) values (l.categoria_id, l.codigo);
    end if;

  elsif v_tipo = 'remover_posicao' then
    if l.id is null then raise exception 'Diga qual posicao remover.'; end if;
    if l.desenvolvedor_id is not null then
      raise exception 'So da para remover uma vaga. Tire a pessoa da posicao antes.';
    end if;
    delete from rtm.vinculos where id = l.id;

  else
    raise exception 'Acao % desconhecida. Nada foi alterado.', coalesce(v_tipo, '(vazia)');
  end if;

  return rtm.estrutura() || extra;
end $$;

-- Novo desenvolvedor pelo portal (tela Equipe), agora dentro de uma categoria:
-- ganha a primeira vaga dela (ou a proxima posicao). Login que ja existe sem
-- posicao (conta do modulo antigo) passa a ser da pessoa nova.
drop function if exists rtm.desenvolvedor_criar(text, text);
create or replace function rtm.desenvolvedor_criar(p_login text, p_nome text, p_categoria text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_cat text := rtm._cat_escrita(p_categoria);
  v_login text := lower(btrim(coalesce(p_login, '')));
  v_nome text := btrim(coalesce(p_nome, ''));
  v_email text;
  d rtm.desenvolvedores;
  l rtm.vinculos;
  v_conta boolean;
  v_antiga boolean := false;
begin
  if v_login !~ '^[a-z0-9][a-z0-9._-]{1,29}$' then
    raise exception 'Login invalido. Use de 2 a 30 letras minusculas, numeros, ponto ou traco, sem espaco (exemplo: dc4).';
  end if;
  if length(v_nome) < 3 or length(v_nome) > 80 then
    raise exception 'Escreva o nome do desenvolvedor (de 3 a 80 letras).';
  end if;
  v_email := v_login || '@band.com.br';
  v_conta := exists (select 1 from auth.users u where lower(u.email) = v_email);

  select * into d from rtm.desenvolvedores where login = v_login or email = v_email;
  if found then
    select * into l from rtm.vinculos where desenvolvedor_id = d.id and categoria_id = v_cat and fim is null;
    -- mesmo cadastro, repetido: devolve sem erro
    if d.login = v_login and d.nome = v_nome and l.id is not null then
      return jsonb_build_object('ok', true, 'login', d.login, 'email', d.email, 'nome', d.nome, 'ordem', d.ordem,
                                'codigo', l.codigo, 'contaCriada', v_conta, 'jaExistia', true);
    end if;
    if d.login = v_login and not exists (select 1 from rtm.vinculos x where x.desenvolvedor_id = d.id and x.fim is null) then
      update rtm.desenvolvedores set nome = v_nome, ativo = true, senha_propria = false, atualizado_em = now()
       where id = d.id returning * into d;
      v_antiga := true;
    else
      raise exception 'O login % ja existe (%). Escolha outro.', v_login, d.nome;
    end if;
  else
    if v_conta then
      raise exception 'Ja existe no Supabase uma conta com o e-mail %, que nao foi criada pelo portal. Escolha outro login.', v_email;
    end if;
    insert into rtm.desenvolvedores (login, email, nome, ordem)
    values (v_login, v_email, v_nome, (select coalesce(max(x.ordem), 0) + 1 from rtm.desenvolvedores x))
    returning * into d;
  end if;

  select * into l from rtm.vinculos
   where categoria_id = v_cat and fim is null and desenvolvedor_id is null
   order by length(codigo), codigo limit 1 for update;
  if l.id is null then
    insert into rtm.vinculos (categoria_id, codigo, desenvolvedor_id, inicio)
    values (v_cat, rtm._proximo_codigo(v_cat), d.id, (now() at time zone 'America/Sao_Paulo')::date)
    returning * into l;
  else
    update rtm.vinculos set desenvolvedor_id = d.id, inicio = (now() at time zone 'America/Sao_Paulo')::date
     where id = l.id returning * into l;
  end if;

  return jsonb_build_object('ok', true, 'login', d.login, 'email', d.email, 'nome', d.nome, 'ordem', d.ordem,
                            'codigo', l.codigo, 'contaCriada', v_conta, 'contaAntiga', v_antiga, 'jaExistia', false);
end $$;

-- ============================================================================
-- 6. AS FUNCOES QUE JA EXISTEM, AGORA COM A CATEGORIA
--   As que ganham o parametro p_categoria saem e voltam com ele (o Supabase
--   nao aceita duas versoes da mesma funcao com parametros diferentes).
-- ============================================================================

drop function if exists rtm.sincronizar(text, boolean);
drop function if exists rtm.gravar_visitas(jsonb);
drop function if exists rtm.minhas_visitas(integer);
drop function if exists rtm.minhas_frentes();
drop function if exists rtm.minhas_pesquisas(jsonb);
drop function if exists rtm.minha_pesquisa(text);
drop function if exists rtm.gravar_pesquisas(jsonb);
drop function if exists rtm.desenvolvedores_lista();
drop function if exists rtm.roteiros();
drop function if exists rtm.roteiro_completo(text);
drop function if exists rtm.publicar_roteiro(jsonb);
drop function if exists rtm.visitas_todas(timestamp with time zone, text, integer);
drop function if exists rtm.mensagem_gravar(jsonb);
drop function if exists rtm.mensagens_painel();
drop function if exists rtm.frentes();
drop function if exists rtm.frentes_salvar(jsonb);
drop function if exists rtm.formularios();
drop function if exists rtm.formulario_salvar(jsonb);
drop function if exists rtm.pesquisa_publicar(jsonb);
drop function if exists rtm.pesquisas();
drop function if exists rtm.pesquisa_dados(text, text, timestamp with time zone);
drop function if exists rtm.pesquisa_respostas_do_dia(text);

-- quem_sou
create or replace function rtm.quem_sou()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
      'precisaCriarSenha', not d.senha_propria,
      'categorias', rtm._categorias_do_dev(d.id));
  end if;

  select * into c from rtm.coordenadores where auth_id = auth.uid();
  if not found then
    select * into c from rtm.coordenadores where email = v_email and auth_id is null;
    if found then
      update rtm.coordenadores set auth_id = auth.uid() where id = c.id returning * into c;
    end if;
  end if;
  if c.id is not null and c.ativo then
    -- "papel" continua coordenador (o portal antigo segue entrando); o portal novo le o "perfil"
    return jsonb_build_object('ok', true, 'papel', 'coordenador',
      'perfil', case when c.admin then 'admin' else 'responsavel' end,
      'id', c.id, 'email', c.email, 'nome', c.nome, 'cargo', coalesce(c.cargo, ''),
      'categorias', coalesce((select jsonb_agg(k.id order by k.ordem) from rtm.categorias k
                               where k.responsavel_id = c.id), '[]'::jsonb),
      'precisaCriarSenha', false);
  end if;

  raise exception 'Sem acesso ao RTM: esta conta nao e de um desenvolvedor nem de um coordenador.';
end $function$;

-- sincronizar
create or replace function rtm.sincronizar(p_versao text DEFAULT NULL::text, p_restaurar boolean DEFAULT false, p_categoria text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_dev uuid := rtm._exige_dev();
  v_cat text := rtm._cat_app(p_categoria);
  d rtm.desenvolvedores;
  v_pub rtm.roteiros_publicados;
  v_pos smallint;
  saida jsonb;
begin
  select * into d from rtm.desenvolvedores where id = v_dev;
  select * into v_pub from rtm.roteiros_publicados where em_uso and categoria_id = v_cat;

  saida := jsonb_build_object('ok', true,
    'versao', (select valor from rtm.app_meta where chave = 'versao_schema'),
    'servidor', now(),
    'categoria', v_cat,
    'eu', jsonb_build_object('login', d.login, 'nome', d.nome, 'ordem', d.ordem,
                             'categorias', rtm._categorias_do_dev(v_dev)));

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
                   'km', p.km, 'segmento', coalesce(p.segmento, ''), 'cidade', coalesce(p.cidade, ''),
                   'sv', coalesce(p.sv, ''), 'gc', coalesce(p.gc, ''), 'consultor', coalesce(p.consultor, '')) order by p.km) as lista
            from rtm.clientes_proximos p
           where p.versao = v_pub.versao and p.dev = v_pos
           group by p.dev, p.dia) x), '{}'::jsonb)));
  end if;

  saida := saida || jsonb_build_object('mensagens', coalesce((
    select jsonb_agg(rtm._msg_json(m) order by m.criado_em desc)
      from rtm.mensagens m
     where m.apagada_em is null and m.categoria_id = v_cat
       and (m.para_desenvolvedor is null or m.para_desenvolvedor = v_dev)
       and (m.ativar_em is null or m.ativar_em <= now())
       and (m.expira_em is null or m.expira_em >= now())), '[]'::jsonb));

  if p_restaurar then
    saida := saida || jsonb_build_object(
      'visitas', coalesce((select jsonb_agg(rtm._visita_json(v, d.login) order by v.recebido_em desc)
                             from (select * from rtm.visitas where desenvolvedor_id = v_dev and categoria_id = v_cat
                                    order by recebido_em desc limit 3000) v), '[]'::jsonb),
      'visitasTotal', (select count(*) from rtm.visitas where desenvolvedor_id = v_dev and categoria_id = v_cat));
  end if;
  return saida;
end $function$;

-- gravar_visitas
create or replace function rtm.gravar_visitas(p_visitas jsonb, p_categoria text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_dev uuid := rtm._exige_dev();
  v_cat text := rtm._cat_app(p_categoria);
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
      categoria_id, cnpj, desenvolvedor_id, dev, email,
      nome, existe, dias, dias_texto, abre, fecha, canal, cad_band, vende, fornec,
      interesse, sac, sac_protocolo, motivo, esteve_no_local, reagendado_para, tel, obs,
      rota, sv, consultor, bairro, cep, endereco, cnae, dia_roteiro, data_plan, dow_plan,
      data, inicio_hora, hora, duracao_min, duracao_seg, dow, no_prazo,
      lat_ref, lon_ref, gps_lat, gps_lon, gps_acc, dist,
      foto_url, foto_caminho, quando, recebido_em)
    values (
      v_cat, v_cnpj, v_dev, coalesce(rtm._t(v, 'dev'), d.nome), coalesce(rtm._t(v, 'email'), d.email),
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
    on conflict (categoria_id, cnpj) do update set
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
end $function$;

-- minhas_visitas
create or replace function rtm.minhas_visitas(p_limite integer DEFAULT 3000, p_categoria text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_dev uuid := rtm._exige_dev();
  v_cat text := rtm._cat_app(p_categoria);
  v_login text := (select login from rtm.desenvolvedores where id = v_dev);
begin
  return jsonb_build_object('ok', true,
    'visitas', coalesce((select jsonb_agg(rtm._visita_json(v, v_login) order by v.recebido_em desc)
                           from (select * from rtm.visitas where desenvolvedor_id = v_dev and categoria_id = v_cat
                                  order by recebido_em desc
                                  limit least(greatest(coalesce(p_limite, 3000), 1), 3000)) v),
                        '[]'::jsonb),
    'total', (select count(*) from rtm.visitas where desenvolvedor_id = v_dev and categoria_id = v_cat));
end $function$;

-- minhas_frentes
create or replace function rtm.minhas_frentes(p_categoria text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_dev uuid := rtm._exige_dev();
  v_cat text := rtm._cat_app(p_categoria);
begin
  return jsonb_build_object('ok', true, 'frentes', coalesce((
    select jsonb_agg(jsonb_build_object(
             'id', f.id, 'tipo', f.tipo,
             'inicio', to_char(f.inicio, 'YYYY-MM-DD'), 'prazo', to_char(f.prazo, 'YYYY-MM-DD'),
             'ordem', f.ordem) order by f.ordem, f.id)
      from rtm.frentes f
     where f.categoria_id = v_cat and (f.tipo = 'prospeccao'
        or exists (select 1 from rtm.pesquisas q
                    where q.id = f.id and q.status = 'ativa' and q.categoria_id = v_cat
                      and exists (select 1 from rtm.pesquisa_clientes c
                                   where c.pesquisa_id = q.id and c.desenvolvedor_id = v_dev)))),
    '[]'::jsonb));
end $function$;

-- minhas_pesquisas
create or replace function rtm.minhas_pesquisas(p_versoes jsonb DEFAULT NULL::jsonb, p_categoria text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_dev uuid := rtm._exige_dev();
  v_cat text := rtm._cat_app(p_categoria);
  p record;
  v_versao text;
  saida jsonb := '[]'::jsonb;
begin
  for p in
    select q.id, q.nome, q.revisao, q.perguntas
      from rtm.pesquisas q
      left join rtm.frentes f on f.id = q.id and f.categoria_id = q.categoria_id
     where q.status = 'ativa' and q.categoria_id = v_cat
       and exists (select 1 from rtm.pesquisa_clientes c
                    where c.pesquisa_id = q.id and c.desenvolvedor_id = v_dev)
     order by coalesce(f.ordem, 100000), q.criada_em, q.id
  loop
    v_versao := p.id || '.' || p.revisao;
    if jsonb_typeof(p_versoes) = 'object' and (p_versoes ->> p.id) = v_versao then
      saida := saida || jsonb_build_object('id', p.id, 'versao', v_versao, 'igual', true);
    else
      saida := saida || jsonb_build_object('id', p.id, 'versao', v_versao, 'nome', p.nome,
        'perguntas', p.perguntas,
        'clientes', coalesce((
          select jsonb_agg(jsonb_build_object(
                   'cod', c.cod, 'nome', coalesce(c.nome, ''), 'lat', c.lat, 'lon', c.lon,
                   'rota', coalesce(c.rota, ''), 'bairro', coalesce(c.bairro, ''),
                   'cidade', coalesce(c.cidade, ''), 'seg', coalesce(c.segmento, ''),
                   'consultor', coalesce(c.consultor, '')) order by c.rota, c.nome, c.cod)
            from rtm.pesquisa_clientes c
           where c.pesquisa_id = p.id and c.desenvolvedor_id = v_dev), '[]'::jsonb),
        'respostas', coalesce((
          select jsonb_agg(rtm._pesquisa_resposta_json(r, null) order by r.recebido_em)
            from rtm.pesquisa_respostas r
            join rtm.pesquisa_clientes c on c.pesquisa_id = r.pesquisa_id and c.cod = r.cod
           where r.pesquisa_id = p.id and c.desenvolvedor_id = v_dev), '[]'::jsonb));
    end if;
  end loop;
  return jsonb_build_object('ok', true, 'pesquisas', saida);
end $function$;

-- minha_pesquisa
create or replace function rtm.minha_pesquisa(p_versao text DEFAULT NULL::text, p_categoria text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_dev uuid := rtm._exige_dev();
  v_cat text := rtm._cat_app(p_categoria);
  p rtm.pesquisas;
  v_versao text;
begin
  select q.* into p
    from rtm.pesquisas q
    left join rtm.frentes f on f.id = q.id and f.categoria_id = q.categoria_id
   where q.status = 'ativa' and q.perguntas is null and q.categoria_id = v_cat
     and exists (select 1 from rtm.pesquisa_clientes c
                  where c.pesquisa_id = q.id and c.desenvolvedor_id = v_dev)
   order by coalesce(f.ordem, 100000), q.criada_em, q.id
   limit 1;
  if p.id is null then return null; end if;
  v_versao := p.id || '.' || p.revisao;
  if p_versao is not null and p_versao = v_versao then
    return jsonb_build_object('ok', true, 'id', p.id, 'versao', v_versao, 'igual', true);
  end if;
  return jsonb_build_object('ok', true, 'id', p.id, 'versao', v_versao, 'nome', p.nome,
    'clientes', (
      select jsonb_agg(jsonb_build_object(
               'cod', c.cod, 'nome', coalesce(c.nome, ''), 'lat', c.lat, 'lon', c.lon,
               'rota', coalesce(c.rota, ''), 'bairro', coalesce(c.bairro, ''),
               'cidade', coalesce(c.cidade, ''), 'seg', coalesce(c.segmento, ''),
               'consultor', coalesce(c.consultor, '')) order by c.rota, c.nome, c.cod)
        from rtm.pesquisa_clientes c
       where c.pesquisa_id = p.id and c.desenvolvedor_id = v_dev),
    'respostas', coalesce((
      select jsonb_agg(rtm._pesquisa_resposta_json(r, null) order by r.recebido_em)
        from rtm.pesquisa_respostas r
        join rtm.pesquisa_clientes c on c.pesquisa_id = r.pesquisa_id and c.cod = r.cod
       where r.pesquisa_id = p.id and c.desenvolvedor_id = v_dev), '[]'::jsonb));
end $function$;

-- gravar_pesquisas
create or replace function rtm.gravar_pesquisas(p_respostas jsonb, p_categoria text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- p_categoria: o app novo manda; a resposta vai para a pesquisa dela, que ja tem categoria
declare
  v_dev uuid := rtm._exige_dev();
  v jsonb;
  a jsonb;
  v_cod text;
  v_pid text;
  v_sit text;
  v_r jsonb;
  v_ant rtm.pesquisa_respostas;
  v_data date;
  v_regra text;
  v_regras text[];
  n_novas int := 0;
  n_atual int := 0;
  n_ac int := 0;
  recusadas jsonb := '[]'::jsonb;
begin
  if p_respostas is null or jsonb_typeof(p_respostas) <> 'array' then
    raise exception 'Envio sem a lista de pesquisas.';
  end if;
  if jsonb_array_length(p_respostas) > 200 then
    raise exception 'Mande no maximo 200 pesquisas por envio (vieram %).', jsonb_array_length(p_respostas);
  end if;

  for v in select * from jsonb_array_elements(p_respostas) loop
    v_cod := rtm._t(v, 'cod');
    if v_cod is null then
      recusadas := recusadas || jsonb_build_object('cod', '', 'motivo', 'sem o codigo do cliente');
      continue;
    end if;

    -- de qual pesquisa: a que o app informou; sem isso, a pesquisa ativa em
    -- que este cliente esta (primeiro a que e deste desenvolvedor, depois a
    -- mais antiga)
    v_pid := coalesce(rtm._t(v, 'pesquisa'),
                      nullif(regexp_replace(coalesce(rtm._t(v, 'versao'), ''), '\.[0-9]+$', ''), ''));
    if v_pid is null or not exists (select 1 from rtm.pesquisas where id = v_pid) then
      v_pid := null;
      select q.id into v_pid
        from rtm.pesquisas q
        join rtm.pesquisa_clientes c on c.pesquisa_id = q.id and c.cod = v_cod
       where q.status = 'ativa'
       order by (c.desenvolvedor_id = v_dev) desc nulls last, q.criada_em, q.id
       limit 1;
    end if;
    if v_pid is null or not exists (select 1 from rtm.pesquisa_clientes c
                                     where c.pesquisa_id = v_pid and c.cod = v_cod) then
      recusadas := recusadas || jsonb_build_object('cod', v_cod, 'pesquisa', v_pid,
                                  'motivo', 'cliente fora da pesquisa');
      continue;
    end if;

    v_sit := rtm._t(v, 'situacao');
    v_r := v -> 'r';
    if v_sit is null or v_sit !~ '^[a-z0-9_]{1,30}$' or v_r is null or jsonb_typeof(v_r) <> 'object' then
      recusadas := recusadas || jsonb_build_object('cod', v_cod, 'pesquisa', v_pid,
                                  'motivo', 'pesquisa sem a situacao ou sem as respostas');
      continue;
    end if;
    if length(v_r::text) > 20000 then
      recusadas := recusadas || jsonb_build_object('cod', v_cod, 'pesquisa', v_pid,
                                  'motivo', 'respostas grandes demais');
      continue;
    end if;

    -- guarda o que havia antes, se o conteudo mudou
    v_ant := null;
    select * into v_ant from rtm.pesquisa_respostas where pesquisa_id = v_pid and cod = v_cod;
    if v_ant.id is not null
       and (v_ant.respostas is distinct from v_r or v_ant.situacao is distinct from v_sit) then
      insert into rtm.pesquisa_respostas_anteriores (resposta_id, linha) values (v_ant.id, to_jsonb(v_ant));
    end if;

    v_data := coalesce(rtm._data(v ->> 'data'), (now() at time zone 'America/Sao_Paulo')::date);

    insert into rtm.pesquisa_respostas as t (
      pesquisa_id, cod, desenvolvedor_id, situacao, respostas, data, hora, quando,
      duracao_seg, tentativas, gps_lat, gps_lon, gps_acc, dist_m, recebido_em)
    values (
      v_pid, v_cod, v_dev, v_sit, v_r, v_data, rtm._hora(v ->> 'hora'), rtm._momento(v ->> 'quando'),
      -- sem o numero fica vazio (e nao zero): "greatest" sozinho trocaria vazio por 0
      case when rtm._n(v ->> 'duracao_seg') is not null
           then least(greatest(round(rtm._n(v ->> 'duracao_seg')), 0), 864000)::integer end,
      least(greatest(coalesce(round(rtm._n(v ->> 'tentativas')), 1), 1), 999)::smallint,
      rtm._n(v ->> 'gps_lat'), rtm._n(v ->> 'gps_lon'), rtm._n(v ->> 'gps_acc'),
      case when rtm._n(v ->> 'dist') is not null
           then least(greatest(round(rtm._n(v ->> 'dist')), 0), 100000000)::integer end,
      now())
    on conflict (pesquisa_id, cod) do update set
      desenvolvedor_id = excluded.desenvolvedor_id,
      situacao = excluded.situacao,
      respostas = excluded.respostas,
      data = excluded.data,
      hora = coalesce(excluded.hora, t.hora),
      quando = coalesce(excluded.quando, t.quando),
      duracao_seg = coalesce(excluded.duracao_seg, t.duracao_seg),
      tentativas = greatest(coalesce(excluded.tentativas, 1), coalesce(t.tentativas, 1)),
      gps_lat = coalesce(excluded.gps_lat, t.gps_lat),
      gps_lon = coalesce(excluded.gps_lon, t.gps_lon),
      gps_acc = coalesce(excluded.gps_acc, t.gps_acc),
      dist_m = coalesce(excluded.dist_m, t.dist_m),
      recebido_em = now();

    if v_ant.id is null then n_novas := n_novas + 1; else n_atual := n_atual + 1; end if;

    -- acompanhamentos que esta resposta pede
    v_regras := array[]::text[];
    if jsonb_typeof(v -> 'acomp') = 'array' then
      for a in select * from jsonb_array_elements(v -> 'acomp') loop
        v_regra := rtm._t(a, 'id');
        if v_regra is null or v_regra !~ '^[a-z0-9_]{1,40}$' or rtm._t(a, 't') is null then
          continue;
        end if;
        v_regras := v_regras || v_regra;
        insert into rtm.pesquisa_acompanhamentos as k (
          pesquisa_id, cod, regra, nivel, titulo, para, prazo, desenvolvedor_id, historico)
        values (
          v_pid, v_cod, v_regra,
          case when rtm._t(a, 'n') in ('urgente', 'alto', 'normal', 'oportunidade')
               then rtm._t(a, 'n') else 'normal' end,
          left(rtm._t(a, 't'), 200), left(rtm._t(a, 'para'), 60),
          v_data + least(greatest(coalesce(round(rtm._n(a ->> 'dias')), 7), 0), 120)::integer,
          v_dev,
          jsonb_build_array(jsonb_build_object('em', now(), 'por', 'app', 'status', 'aberto')))
        on conflict (pesquisa_id, cod, regra) do update set
          nivel = excluded.nivel,
          titulo = excluded.titulo,
          -- tinha sido cancelado e a resposta voltou a pedir: reabre
          status = case when k.status = 'cancelado' then 'aberto' else k.status end,
          prazo = case when k.status = 'cancelado' then excluded.prazo else k.prazo end,
          historico = case when k.status = 'cancelado'
                           then k.historico || jsonb_build_object('em', now(), 'por', 'app',
                                  'status', 'aberto', 'nota', 'Reaberto: a resposta voltou a pedir')
                           else k.historico end,
          atualizado_em = case when k.status = 'cancelado'
                                 or k.titulo is distinct from excluded.titulo
                                 or k.nivel is distinct from excluded.nivel
                               then now() else k.atualizado_em end;
        n_ac := n_ac + 1;
      end loop;
    end if;

    -- o que a resposta nova deixou de pedir
    update rtm.pesquisa_acompanhamentos k set
      status = case when k.regra = 'retorno' then 'resolvido' else 'cancelado' end,
      resolvido_em = case when k.regra = 'retorno' then now() else k.resolvido_em end,
      historico = k.historico || jsonb_build_object('em', now(), 'por', 'app',
                    'status', case when k.regra = 'retorno' then 'resolvido' else 'cancelado' end,
                    'nota', case when k.regra = 'retorno' then 'O desenvolvedor voltou ao cliente'
                                 else 'A resposta foi corrigida no app' end),
      atualizado_em = now()
    where k.pesquisa_id = v_pid and k.cod = v_cod
      and not (k.regra = any (v_regras))
      and (k.status = 'aberto' or (k.regra = 'retorno' and k.status = 'tratando'));
  end loop;

  return jsonb_build_object('ok', true, 'gravadas', n_novas, 'atualizadas', n_atual,
                            'acompanhamentos', n_ac, 'recusadas', recusadas);
end $function$;

-- desenvolvedores_lista
create or replace function rtm.desenvolvedores_lista(p_categoria text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_cat text := rtm._cat_portal(p_categoria);
begin
  return jsonb_build_object('ok', true, 'desenvolvedores', coalesce((
    select jsonb_agg(jsonb_build_object(
             'id', d.id, 'login', d.login, 'email', d.email, 'nome', d.nome,
             'ordem', d.ordem, 'ativo', d.ativo,
             'contaCriada', u.id is not null,
             'jaEntrou', d.auth_id is not null,
             'senhaPropria', d.senha_propria,
             'ultimoAcesso', u.last_sign_in_at,
             'vinculos', coalesce((select jsonb_agg(jsonb_build_object('categoria', l.categoria_id, 'codigo', l.codigo)
                                                  order by k.ordem)
                                     from rtm.vinculos l join rtm.categorias k on k.id = l.categoria_id
                                    where l.desenvolvedor_id = d.id and l.fim is null), '[]'::jsonb)) order by d.ordem)
      from rtm.desenvolvedores d
      left join auth.users u on u.id = coalesce(d.auth_id,
        (select x.id from auth.users x where lower(x.email) = d.email limit 1))
     where exists (select 1 from rtm.vinculos l where l.desenvolvedor_id = d.id and l.fim is null
                     and ((v_cat = 'todas' and l.categoria_id is not null) or l.categoria_id = v_cat))), '[]'::jsonb));
end $function$;

-- desenvolvedor_salvar
create or replace function rtm.desenvolvedor_salvar(p_login text, p_nome text DEFAULT NULL::text, p_ativo boolean DEFAULT NULL::boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare d rtm.desenvolvedores;
begin
  perform rtm._exige_coord();
  select * into d from rtm.desenvolvedores where login = lower(btrim(p_login));
  if found and not rtm._pode_dev(d.id) then
    raise exception 'Sem acesso a %: ele nao esta numa categoria sua.', d.nome;
  end if;
  update rtm.desenvolvedores
     set nome = coalesce(nullif(btrim(p_nome), ''), nome),
         ativo = coalesce(p_ativo, ativo),
         atualizado_em = now()
   where login = lower(btrim(p_login))
  returning * into d;
  if not found then raise exception 'Desenvolvedor % nao encontrado.', p_login; end if;
  return jsonb_build_object('ok', true, 'login', d.login, 'nome', d.nome, 'ativo', d.ativo);
end $function$;

-- voltar_senha_padrao
create or replace function rtm.voltar_senha_padrao(p_login text, p_senha text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
  if not rtm._pode_dev(d.id) then
    raise exception 'Sem acesso a %: ele nao esta numa categoria sua.', d.nome;
  end if;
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
end $function$;

-- roteiros
create or replace function rtm.roteiros(p_categoria text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_cat text := rtm._cat_portal(p_categoria);
begin
  return jsonb_build_object('ok', true, 'roteiros', coalesce((
    select jsonb_agg(jsonb_build_object(
             'versao', p.versao, 'categoria', p.categoria_id,
             'publicadoEm', p.publicado_em,
             'publicadoPor', coalesce(c.nome, ''),
             'escopo', coalesce(p.escopo, ''),
             'inicio', coalesce(to_char(p.inicio, 'YYYY-MM-DD'), ''),
             'porDia', p.por_dia,
             'devs', coalesce(to_jsonb(p.devs), '[]'::jsonb),
             'clientes', p.clientes, 'vizinhos', p.vizinhos,
             'emUso', p.em_uso) order by p.publicado_em desc)
      from rtm.roteiros_publicados p
      left join rtm.coordenadores c on c.id = p.publicado_por
     where ((v_cat = 'todas' and p.categoria_id is not null) or p.categoria_id = v_cat)), '[]'::jsonb));
end $function$;

-- roteiro_completo
create or replace function rtm.roteiro_completo(p_versao text DEFAULT NULL::text, p_categoria text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_pub rtm.roteiros_publicados;
  v_cat text := rtm._cat_portal(p_categoria);
begin
  if p_versao is null then
    select * into v_pub from rtm.roteiros_publicados where em_uso and categoria_id = v_cat;
  else
    select * into v_pub from rtm.roteiros_publicados x where x.versao = p_versao and ((v_cat = 'todas' and x.categoria_id is not null) or x.categoria_id = v_cat);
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
                   'km', p.km, 'segmento', coalesce(p.segmento, ''), 'cidade', coalesce(p.cidade, ''),
                   'sv', coalesce(p.sv, ''), 'gc', coalesce(p.gc, ''), 'consultor', coalesce(p.consultor, '')) order by p.km) as lista
          from rtm.clientes_proximos p where p.versao = v_pub.versao
         group by p.dev, p.dia) x), '{}'::jsonb)));
end $function$;

-- publicar_roteiro
create or replace function rtm.publicar_roteiro(p_plano jsonb, p_categoria text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_coord uuid := rtm._exige_coord();
  v_cat text := rtm._cat_escrita(p_categoria);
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
    if not exists (select 1 from rtm.vinculos l where l.desenvolvedor_id = v_id and l.categoria_id = v_cat and l.fim is null) then
      raise exception 'O desenvolvedor % nao esta na categoria %. Nada foi publicado.', v_login, v_cat;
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

  insert into rtm.roteiros_publicados (categoria_id, versao, publicado_por, escopo, inicio, por_dia, devs, em_uso)
  values (v_cat, v_versao, v_coord, rtm._t(p_plano, 'escopo'), rtm._data(p_plano ->> 'inicio'),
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
      insert into rtm.clientes_proximos (versao, dev, dia, cod, nome, lat, lon, rota, bairro, km,
                                         segmento, cidade, sv, gc, consultor)
      select v_versao, m[1]::smallint, m[2]::smallint, x ->> 'cod', rtm._t(x, 'nome'),
             rtm._n(x ->> 'lat'), rtm._n(x ->> 'lon'), rtm._t(x, 'rota'), rtm._t(x, 'bairro'),
             rtm._n(x ->> 'km'), rtm._t(x, 'segmento'), rtm._t(x, 'cidade'), rtm._t(x, 'sv'),
             rtm._t(x, 'gc'), rtm._t(x, 'consultor')
        from jsonb_array_elements(p_plano -> 'vizinhos' -> k) x
       where rtm._t(x, 'cod') is not null;
      n_viz := n_viz + (select count(*) from jsonb_array_elements(p_plano -> 'vizinhos' -> k) x
                         where rtm._t(x, 'cod') is not null);
    end loop;
  end if;

  update rtm.roteiros_publicados set clientes = n_cli, vizinhos = n_viz where versao = v_versao;
  update rtm.roteiros_publicados set em_uso = false where em_uso and categoria_id = v_cat;
  update rtm.roteiros_publicados set em_uso = true where versao = v_versao;

  return jsonb_build_object('ok', true, 'versao', v_versao, 'categoria', v_cat, 'clientes', n_cli, 'vizinhos', n_viz);
end $function$;

-- visitas_todas
create or replace function rtm.visitas_todas(p_desde timestamp with time zone DEFAULT NULL::timestamp with time zone, p_cnpj text DEFAULT NULL::text, p_limite integer DEFAULT 5000, p_categoria text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_lim int := least(greatest(coalesce(p_limite, 5000), 1), 5000);
  v_lista jsonb;
  v_n int;
  v_ult_em timestamptz;
  v_ult_cnpj text;
  v_cat text := rtm._cat_portal(p_categoria);
begin
  select coalesce(jsonb_agg(rtm._visita_json(v, d.login) order by v.recebido_em, v.cnpj), '[]'::jsonb),
         count(*), max(v.recebido_em)
    into v_lista, v_n, v_ult_em
    from (select * from rtm.visitas x
           where ((v_cat = 'todas' and x.categoria_id is not null) or x.categoria_id = v_cat)
             and (p_desde is null
              or (x.recebido_em, x.cnpj) > (p_desde, coalesce(p_cnpj, '')))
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
end $function$;

-- mensagem_gravar
create or replace function rtm.mensagem_gravar(p_msg jsonb, p_categoria text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_coord uuid := rtm._exige_coord();
  v_cat text := rtm._cat_escrita(p_categoria);
  v_dest text := rtm._t(p_msg, 'dev');
  v_para uuid;
  v_id text;
begin
  if rtm._t(p_msg, 'titulo') is null and rtm._t(p_msg, 'texto') is null then
    raise exception 'Mensagem vazia: escreva um titulo ou um texto.';
  end if;
  if v_dest is not null and lower(v_dest) <> 'todos' then
    select x.id into v_para from rtm.desenvolvedores x
     where (x.login = lower(v_dest) or lower(x.nome) = lower(v_dest))
       and exists (select 1 from rtm.vinculos l where l.desenvolvedor_id = x.id and l.categoria_id = v_cat and l.fim is null)
     order by (x.login = lower(v_dest)) desc limit 1;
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

  insert into rtm.mensagens (categoria_id, titulo, texto, imagem_url, imagem_caminho, para_desenvolvedor, dev,
                             tipo, ativar_em, expira_em, autor, criado_por)
  values (v_cat, rtm._t(p_msg, 'titulo'), rtm._t(p_msg, 'texto'),
          case when rtm._t(p_msg, 'imagem') like 'http%' then rtm._t(p_msg, 'imagem') end,
          rtm._t(p_msg, 'imagemCaminho'), v_para, coalesce(v_dest, 'todos'),
          coalesce(rtm._t(p_msg, 'tipo'), 'aviso'),
          rtm._momento(p_msg ->> 'ativarEm'), rtm._momento(p_msg ->> 'expiraEm'),
          coalesce(rtm._t(p_msg, 'autor'), (select nome from rtm.coordenadores where id = v_coord)),
          v_coord)
  returning id into v_id;
  return jsonb_build_object('ok', true, 'id', v_id);
end $function$;

-- mensagem_apagar
create or replace function rtm.mensagem_apagar(p_id text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  n int;
  v_c text;
begin
  perform rtm._exige_coord();
  select categoria_id into v_c from rtm.mensagens where id = p_id;
  if v_c is null and not rtm._sou_admin() then raise exception 'Mensagem % nao encontrada.', p_id; end if;
  if v_c is not null then perform rtm._cat_escrita(v_c); end if;
  update rtm.mensagens set apagada_em = now() where id = p_id and apagada_em is null;
  get diagnostics n = row_count;
  return jsonb_build_object('ok', true, 'apagadas', n);
end $function$;

-- mensagens_painel
create or replace function rtm.mensagens_painel(p_categoria text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_cat text := rtm._cat_portal(p_categoria);
begin
  return jsonb_build_object('ok', true, 'mensagens', coalesce((
    select jsonb_agg(rtm._msg_json(m) || jsonb_build_object(
             'recebeu', (select count(*) from rtm.mensagens_recebidas r where r.msg_id = m.id),
             'leu', (select count(*) from rtm.mensagens_recebidas r
                      where r.msg_id = m.id and r.lido_em is not null))
             order by m.criado_em desc)
      from rtm.mensagens m where m.apagada_em is null and ((v_cat = 'todas' and m.categoria_id is not null) or m.categoria_id = v_cat)), '[]'::jsonb));
end $function$;

-- frentes
create or replace function rtm.frentes(p_categoria text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_cat text := rtm._cat_portal(p_categoria);
begin
  return jsonb_build_object('ok', true, 'frentes', coalesce((
    select jsonb_agg(jsonb_build_object(
             'id', f.id, 'tipo', f.tipo,
             'inicio', to_char(f.inicio, 'YYYY-MM-DD'), 'prazo', to_char(f.prazo, 'YYYY-MM-DD'),
             'ordem', f.ordem) order by f.ordem, f.id)
      from rtm.frentes f
     where f.categoria_id = v_cat
       and (f.tipo = 'prospeccao'
        or exists (select 1 from rtm.pesquisas q where q.id = f.id and q.categoria_id = v_cat))), '[]'::jsonb));
end $function$;

-- frentes_salvar
create or replace function rtm.frentes_salvar(p_frentes jsonb, p_categoria text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_coord uuid := rtm._exige_coord();
  v_cat text := rtm._cat_escrita(p_categoria);
  f jsonb;
  v_id text;
  v_tipo text;
  v_ini date;
  v_fim date;
  v_vistos text[] := array[]::text[];
  n int := 0;
begin
  if p_frentes is null or jsonb_typeof(p_frentes) <> 'array' or jsonb_array_length(p_frentes) = 0 then
    raise exception 'Envio sem a lista das frentes. Nada foi gravado.';
  end if;
  if jsonb_array_length(p_frentes) > 50 then
    raise exception 'Mande no maximo 50 frentes por vez (vieram %). Nada foi gravado.',
      jsonb_array_length(p_frentes);
  end if;

  for f in select * from jsonb_array_elements(p_frentes) loop
    n := n + 1;
    v_id := rtm._t(f, 'id');
    if v_id is null then
      raise exception 'A frente % da lista veio sem identificacao. Nada foi gravado.', n;
    end if;
    if v_id = any (v_vistos) then
      raise exception 'A frente % veio repetida na lista. Nada foi gravado.', v_id;
    end if;
    v_vistos := v_vistos || v_id;

    if v_id = 'prospeccao' then
      v_tipo := 'prospeccao';
    elsif exists (select 1 from rtm.pesquisas q where q.id = v_id and q.categoria_id = v_cat) then
      v_tipo := 'pesquisa';
    else
      raise exception 'Frente % nao encontrada: nao e a prospeccao nem uma pesquisa publicada. Nada foi gravado.', v_id;
    end if;

    v_ini := null;
    v_fim := null;
    if rtm._t(f, 'inicio') is not null then
      v_ini := rtm._data(f ->> 'inicio');
      if v_ini is null then
        raise exception 'Frente %: data de comeco invalida (%). Nada foi gravado.', v_id, f ->> 'inicio';
      end if;
    end if;
    if rtm._t(f, 'prazo') is not null then
      v_fim := rtm._data(f ->> 'prazo');
      if v_fim is null then
        raise exception 'Frente %: prazo final invalido (%). Nada foi gravado.', v_id, f ->> 'prazo';
      end if;
    end if;
    if v_ini is not null and v_fim is not null and v_fim < v_ini then
      raise exception 'Frente %: o prazo final nao pode ser antes do comeco. Nada foi gravado.', v_id;
    end if;

    insert into rtm.frentes as t (categoria_id, id, tipo, inicio, prazo, ordem, atualizada_por)
    values (v_cat, v_id, v_tipo, v_ini, v_fim,
            least(greatest(coalesce(round(rtm._n(f ->> 'ordem')), n), 1), 9999)::integer, v_coord)
    on conflict (categoria_id, id) do update set
      inicio = excluded.inicio,
      prazo = excluded.prazo,
      ordem = excluded.ordem,
      atualizada_em = now(),
      atualizada_por = excluded.atualizada_por;
  end loop;

  return jsonb_build_object('ok', true, 'frentes', n);
end $function$;

-- formularios
create or replace function rtm.formularios(p_categoria text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_cat text := rtm._cat_portal(p_categoria);
begin
  return jsonb_build_object('ok', true, 'formularios', coalesce((
    select jsonb_agg(jsonb_build_object(
             'id', f.id, 'categoria', f.categoria_id, 'nome', f.nome, 'perguntas', f.perguntas,
             'criadoEm', f.criado_em, 'atualizadoEm', f.atualizado_em,
             'emUso', (select count(*) from rtm.pesquisas q
                        where q.formulario_id = f.id and q.status = 'ativa'))
             order by lower(f.nome), f.id)
      from rtm.formularios f where ((v_cat = 'todas' and f.categoria_id is not null) or f.categoria_id = v_cat)), '[]'::jsonb));
end $function$;

-- formulario_salvar
create or replace function rtm.formulario_salvar(p_formulario jsonb, p_categoria text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_coord uuid := rtm._exige_coord();
  v_cat text := rtm._cat_escrita(p_categoria);
  v_id text := rtm._t(p_formulario, 'id');
  v_nome text := left(btrim(regexp_replace(coalesce(p_formulario ->> 'nome', ''), '\s+', ' ', 'g')), 80);
  v_base text;
  k int := 1;
begin
  if length(v_nome) < 3 then
    raise exception 'De um nome ao formulario (pelo menos 3 letras). Nada foi gravado.';
  end if;
  perform rtm._formulario_confere(p_formulario -> 'perguntas');
  if exists (select 1 from rtm.formularios f
              where lower(f.nome) = lower(v_nome) and f.id is distinct from v_id and f.categoria_id = v_cat) then
    raise exception 'Ja existe um formulario com o nome "%". Escolha outro nome. Nada foi gravado.', v_nome;
  end if;

  if v_id is null then
    v_base := 'FM' || to_char(now() at time zone 'America/Sao_Paulo', 'YYYYMMDD-HH24MISS');
    v_id := v_base;
    while exists (select 1 from rtm.formularios where id = v_id) loop
      k := k + 1;
      if k > 9 then
        raise exception 'Formularios demais criados neste mesmo segundo. Tente de novo.';
      end if;
      v_id := v_base || '-' || k;
    end loop;
    insert into rtm.formularios (categoria_id, id, nome, perguntas, criado_por)
    values (v_cat, v_id, v_nome, p_formulario -> 'perguntas', v_coord);
  else
    update rtm.formularios
       set nome = v_nome, perguntas = p_formulario -> 'perguntas', atualizado_em = now()
     where id = v_id and categoria_id = v_cat;
    if not found then
      raise exception 'Formulario % nao encontrado. Nada foi gravado.', v_id;
    end if;
  end if;

  return jsonb_build_object('ok', true, 'id', v_id);
end $function$;

-- pesquisa_publicar
create or replace function rtm.pesquisa_publicar(p_pesquisa jsonb, p_categoria text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_coord uuid := rtm._exige_coord();
  v_cat text := rtm._cat_escrita(p_categoria);
  v_form text := rtm._t(p_pesquisa, 'formulario');
  v_perg jsonb := p_pesquisa -> 'perguntas';
  v_manter boolean := coalesce((p_pesquisa ->> 'manter') = 'true', false);
  v_base text;
  v_id text;
  k int := 1;
  n int;
begin
  if rtm._t(p_pesquisa, 'nome') is null then
    raise exception 'Pesquisa sem nome. Nada foi publicado.';
  end if;
  perform rtm._pesquisa_confere_clientes(p_pesquisa -> 'clientes');

  -- as perguntas proprias
  if v_perg is not null and jsonb_typeof(v_perg) = 'null' then v_perg := null; end if;
  if v_form is not null and not exists (select 1 from rtm.formularios where id = v_form and categoria_id = v_cat) then
    raise exception 'Formulario % nao encontrado. Nada foi publicado.', v_form;
  end if;
  if v_form is not null and v_perg is null then
    raise exception 'A pesquisa veio com o formulario mas sem as perguntas. Nada foi publicado.';
  end if;
  if v_perg is not null then
    perform rtm._formulario_confere(v_perg);
  end if;

  if v_manter and (select count(*) from rtm.pesquisas where status = 'ativa' and categoria_id = v_cat) >= 8 then
    raise exception 'Ja ha 8 pesquisas ativas. Encerre uma antes de publicar outra. Nada foi publicado.';
  end if;

  v_base := 'PQ' || to_char(now() at time zone 'America/Sao_Paulo', 'YYYYMMDD-HH24MISS');
  v_id := v_base;
  while exists (select 1 from rtm.pesquisas where id = v_id) loop
    k := k + 1;
    if k > 9 then
      raise exception 'Pesquisas demais publicadas neste mesmo segundo. Tente de novo.';
    end if;
    v_id := v_base || '-' || k;
  end loop;

  if not v_manter then
    update rtm.pesquisas set status = 'encerrada', encerrada_em = now(), atualizada_em = now()
     where status = 'ativa' and categoria_id = v_cat;
  end if;
  insert into rtm.pesquisas (categoria_id, id, nome, escopo, base_versao, criada_por, formulario_id, perguntas)
  values (v_cat, v_id, left(rtm._t(p_pesquisa, 'nome'), 120), left(rtm._t(p_pesquisa, 'escopo'), 300),
          left(rtm._t(p_pesquisa, 'baseVersao'), 60), v_coord, v_form, v_perg);

  insert into rtm.pesquisa_clientes (pesquisa_id, cod, nome, lat, lon, rota, bairro, cidade,
                                     segmento, consultor, sv, gc, desenvolvedor_id)
  select v_id, btrim(c ->> 'cod'), rtm._t(c, 'nome'), rtm._n(c ->> 'lat'), rtm._n(c ->> 'lon'),
         rtm._t(c, 'rota'), rtm._t(c, 'bairro'), rtm._t(c, 'cidade'), rtm._t(c, 'seg'),
         rtm._t(c, 'consultor'), rtm._t(c, 'sv'), rtm._t(c, 'gc'),
         (select d.id from rtm.desenvolvedores d where d.login = lower(btrim(c ->> 'dev'))
             and exists (select 1 from rtm.vinculos l where l.desenvolvedor_id = d.id and l.categoria_id = v_cat and l.fim is null))
    from jsonb_array_elements(p_pesquisa -> 'clientes') c;
  get diagnostics n = row_count;

  return jsonb_build_object('ok', true, 'id', v_id, 'versao', v_id || '.1', 'clientes', n);
end $function$;

-- pesquisa_ajustar
create or replace function rtm.pesquisa_ajustar(p_id text, p_mudanca jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  p rtm.pesquisas;
  k text;
  v_login text;
  v_dev uuid;
  v_status text := rtm._t(p_mudanca, 'status');
  n int;
  n_dist int := 0;
  n_cli int := 0;
begin
  perform rtm._exige_coord();
  select * into p from rtm.pesquisas where id = p_id for update;
  if p.id is null then raise exception 'Pesquisa % nao encontrada.', p_id; end if;
  -- so quem cuida da categoria da pesquisa mexe nela (a de antes das categorias, so o administrador)
  if p.categoria_id is null then
    if not rtm._sou_admin() then raise exception 'Pesquisa % nao encontrada.', p_id; end if;
  else
    perform rtm._cat_escrita(p.categoria_id);
  end if;

  if rtm._t(p_mudanca, 'nome') is not null then
    update rtm.pesquisas set nome = left(rtm._t(p_mudanca, 'nome'), 120) where id = p_id;
  end if;

  if v_status = 'encerrada' then
    update rtm.pesquisas set status = 'encerrada', encerrada_em = now() where id = p_id;
  elsif v_status = 'ativa' then
    if coalesce((p_mudanca ->> 'manter') = 'true', false) then
      if (select count(*) from rtm.pesquisas where status = 'ativa' and id <> p_id
            and categoria_id is not distinct from p.categoria_id) >= 8 then
        raise exception 'Ja ha 8 pesquisas ativas. Encerre uma antes de reativar outra. Nada foi alterado.';
      end if;
    else
      update rtm.pesquisas set status = 'encerrada', encerrada_em = now(), atualizada_em = now()
       where status = 'ativa' and id <> p_id and categoria_id is not distinct from p.categoria_id;
    end if;
    update rtm.pesquisas set status = 'ativa', encerrada_em = null where id = p_id;
  elsif v_status is not null then
    raise exception 'Situacao % desconhecida. Nada foi alterado.', v_status;
  end if;

  if jsonb_typeof(p_mudanca -> 'rotas') = 'object' then
    for k, v_login in select key, lower(btrim(value)) from jsonb_each_text(p_mudanca -> 'rotas') loop
      v_dev := null;
      if coalesce(v_login, '') <> '' then
        select x.id into v_dev from rtm.desenvolvedores x where x.login = v_login and x.ativo
           and (p.categoria_id is null or exists (select 1 from rtm.vinculos l where l.desenvolvedor_id = x.id
                                                    and l.categoria_id = p.categoria_id and l.fim is null));
        if v_dev is null then
          raise exception 'Desenvolvedor % nao encontrado ou desativado. Nada foi alterado.', v_login;
        end if;
      end if;
      update rtm.pesquisa_clientes set desenvolvedor_id = v_dev
       where pesquisa_id = p_id and coalesce(rota, '') = k and desenvolvedor_id is distinct from v_dev;
      get diagnostics n = row_count;
      n_dist := n_dist + n;
    end loop;
  end if;

  if p_mudanca ? 'clientes' then
    perform rtm._pesquisa_confere_clientes(p_mudanca -> 'clientes');
    insert into rtm.pesquisa_clientes as t (pesquisa_id, cod, nome, lat, lon, rota, bairro, cidade,
                                            segmento, consultor, sv, gc, desenvolvedor_id)
    select p_id, btrim(c ->> 'cod'), rtm._t(c, 'nome'), rtm._n(c ->> 'lat'), rtm._n(c ->> 'lon'),
           rtm._t(c, 'rota'), rtm._t(c, 'bairro'), rtm._t(c, 'cidade'), rtm._t(c, 'seg'),
           rtm._t(c, 'consultor'), rtm._t(c, 'sv'), rtm._t(c, 'gc'),
           (select d.id from rtm.desenvolvedores d where d.login = lower(btrim(c ->> 'dev'))
               and (p.categoria_id is null or exists (select 1 from rtm.vinculos l where l.desenvolvedor_id = d.id
                                                        and l.categoria_id = p.categoria_id and l.fim is null)))
      from jsonb_array_elements(p_mudanca -> 'clientes') c
    on conflict (pesquisa_id, cod) do update set
      nome = excluded.nome, lat = excluded.lat, lon = excluded.lon, rota = excluded.rota,
      bairro = excluded.bairro, cidade = excluded.cidade, segmento = excluded.segmento,
      consultor = excluded.consultor, sv = excluded.sv, gc = excluded.gc,
      desenvolvedor_id = excluded.desenvolvedor_id;
    get diagnostics n_cli = row_count;
  end if;

  update rtm.pesquisas set revisao = revisao + 1, atualizada_em = now() where id = p_id
  returning * into p;
  return jsonb_build_object('ok', true, 'id', p.id, 'versao', p.id || '.' || p.revisao,
                            'status', p.status, 'redistribuidos', n_dist, 'clientes', n_cli);
end $function$;

-- pesquisas
create or replace function rtm.pesquisas(p_categoria text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_cat text := rtm._cat_portal(p_categoria);
begin
  return jsonb_build_object('ok', true, 'pesquisas', coalesce((
    select jsonb_agg(jsonb_build_object(
             'id', p.id, 'categoria', p.categoria_id, 'versao', p.id || '.' || p.revisao, 'nome', p.nome,
             'escopo', coalesce(p.escopo, ''), 'baseVersao', coalesce(p.base_versao, ''),
             'status', p.status, 'criadaEm', p.criada_em, 'encerradaEm', p.encerrada_em,
             'formulario', coalesce(p.formulario_id, ''), 'proprias', p.perguntas is not null,
             'clientes', (select count(*) from rtm.pesquisa_clientes c where c.pesquisa_id = p.id),
             'respostas', (select count(*) from rtm.pesquisa_respostas r where r.pesquisa_id = p.id),
             'acompanhamentos', (select count(*) from rtm.pesquisa_acompanhamentos a
                                  where a.pesquisa_id = p.id and a.status in ('aberto', 'tratando')))
             order by p.criada_em desc, p.id desc)
      from rtm.pesquisas p where ((v_cat = 'todas' and p.categoria_id is not null) or p.categoria_id = v_cat)), '[]'::jsonb));
end $function$;

-- pesquisa_dados
create or replace function rtm.pesquisa_dados(p_id text DEFAULT NULL::text, p_versao text DEFAULT NULL::text, p_desde timestamp with time zone DEFAULT NULL::timestamp with time zone, p_categoria text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  p rtm.pesquisas;
  v_versao text;
  v_corte timestamptz := p_desde - interval '2 minutes';
  saida jsonb;
  v_cat text := rtm._cat_portal(p_categoria);
begin
  if p_id is null then
    select * into p from rtm.pesquisas x where ((v_cat = 'todas' and x.categoria_id is not null) or x.categoria_id = v_cat)
     order by (status = 'ativa') desc, criada_em desc, id desc limit 1;
  else
    select * into p from rtm.pesquisas x where x.id = p_id and ((v_cat = 'todas' and x.categoria_id is not null) or x.categoria_id = v_cat);
  end if;
  if p.id is null then return jsonb_build_object('ok', true, 'pesquisa', null); end if;

  v_versao := p.id || '.' || p.revisao;
  saida := jsonb_build_object('ok', true, 'agora', now(),
    'pesquisa', jsonb_build_object('id', p.id, 'versao', v_versao, 'nome', p.nome,
      'escopo', coalesce(p.escopo, ''), 'baseVersao', coalesce(p.base_versao, ''),
      'status', p.status, 'criadaEm', p.criada_em, 'encerradaEm', p.encerrada_em,
      'formulario', coalesce(p.formulario_id, ''), 'perguntas', p.perguntas));

  if p_versao is distinct from v_versao then
    saida := saida || jsonb_build_object('clientes', coalesce((
      select jsonb_agg(jsonb_build_object(
               'cod', c.cod, 'nome', coalesce(c.nome, ''), 'lat', c.lat, 'lon', c.lon,
               'rota', coalesce(c.rota, ''), 'bairro', coalesce(c.bairro, ''),
               'cidade', coalesce(c.cidade, ''), 'seg', coalesce(c.segmento, ''),
               'consultor', coalesce(c.consultor, ''), 'sv', coalesce(c.sv, ''),
               'gc', coalesce(c.gc, ''), 'dev', coalesce(d.login, ''))
               order by c.rota, c.nome, c.cod)
        from rtm.pesquisa_clientes c
        left join rtm.desenvolvedores d on d.id = c.desenvolvedor_id
       where c.pesquisa_id = p.id), '[]'::jsonb));
  end if;

  saida := saida || jsonb_build_object(
    'respostas', coalesce((
      select jsonb_agg(rtm._pesquisa_resposta_json(r, d.login) order by r.recebido_em, r.id)
        from rtm.pesquisa_respostas r
        left join rtm.desenvolvedores d on d.id = r.desenvolvedor_id
       where r.pesquisa_id = p.id and (v_corte is null or r.recebido_em > v_corte)), '[]'::jsonb),
    'acompanhamentos', coalesce((
      select jsonb_agg(rtm._pesquisa_acomp_json(a) order by a.id)
        from rtm.pesquisa_acompanhamentos a
       where a.pesquisa_id = p.id and (v_corte is null or a.atualizado_em > v_corte)), '[]'::jsonb));
  return saida;
end $function$;

-- pesquisa_respostas_do_dia
create or replace function rtm.pesquisa_respostas_do_dia(p_data text DEFAULT NULL::text, p_categoria text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_dia date;
  v_cat text := rtm._cat_portal(p_categoria);
begin
  if nullif(btrim(p_data), '') is null then
    v_dia := (now() at time zone 'America/Sao_Paulo')::date;
  else
    v_dia := rtm._data(p_data);
    if v_dia is null then raise exception 'Data invalida (%).', p_data; end if;
  end if;
  return jsonb_build_object('ok', true, 'data', to_char(v_dia, 'DD/MM/YYYY'),
    'respostas', coalesce((
      select jsonb_agg(rtm._pesquisa_resposta_json(r, d.login)
                       || jsonb_build_object('nome', coalesce(c.nome, ''), 'lat', c.lat, 'lon', c.lon,
                                             'rota', coalesce(c.rota, ''), 'pesquisaNome', q.nome)
                       order by r.hora, r.id)
        from rtm.pesquisa_respostas r
        join rtm.pesquisa_clientes c on c.pesquisa_id = r.pesquisa_id and c.cod = r.cod
        join rtm.pesquisas q on q.id = r.pesquisa_id
        left join rtm.desenvolvedores d on d.id = r.desenvolvedor_id
       where r.data = v_dia and ((v_cat = 'todas' and q.categoria_id is not null) or q.categoria_id = v_cat)), '[]'::jsonb));
end $function$;

-- acompanhamento_salvar
create or replace function rtm.acompanhamento_salvar(p_id bigint, p_mudanca jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_coord uuid := rtm._exige_coord();
  a rtm.pesquisa_acompanhamentos;
  v_status text;
  v_nota text := left(rtm._t(p_mudanca, 'nota'), 1000);
  v_para text := left(rtm._t(p_mudanca, 'para'), 60);
  v_prazo date;
  v_quem text;
begin
  select * into a from rtm.pesquisa_acompanhamentos where id = p_id for update;
  if a.id is null then raise exception 'Acompanhamento % nao encontrado.', p_id; end if;
  if (select categoria_id from rtm.pesquisas where id = a.pesquisa_id) is null then
    if not rtm._sou_admin() then raise exception 'Acompanhamento % nao encontrado.', p_id; end if;
  else
    perform rtm._cat_escrita((select categoria_id from rtm.pesquisas where id = a.pesquisa_id));
  end if;

  v_status := coalesce(rtm._t(p_mudanca, 'status'), a.status);
  if v_status not in ('aberto', 'tratando', 'resolvido', 'cancelado') then
    raise exception 'Situacao % desconhecida. Nada foi alterado.', v_status;
  end if;
  if rtm._t(p_mudanca, 'prazo') is not null then
    v_prazo := rtm._data(p_mudanca ->> 'prazo');
    if v_prazo is null then
      raise exception 'Prazo invalido (%). Nada foi alterado.', p_mudanca ->> 'prazo';
    end if;
  end if;
  select nome into v_quem from rtm.coordenadores where id = v_coord;

  update rtm.pesquisa_acompanhamentos k set
    status = v_status,
    nota = coalesce(v_nota, k.nota),
    para = coalesce(v_para, k.para),
    prazo = coalesce(v_prazo, k.prazo),
    resolvido_em = case when v_status = 'resolvido' then coalesce(k.resolvido_em, now()) end,
    historico = k.historico || jsonb_strip_nulls(jsonb_build_object(
                  'em', now(), 'por', coalesce(v_quem, 'coordenador'), 'status', v_status,
                  'nota', v_nota, 'para', v_para, 'prazo', to_char(v_prazo, 'YYYY-MM-DD'))),
    atualizado_em = now()
  where k.id = p_id
  returning * into a;

  return jsonb_build_object('ok', true, 'acompanhamento', rtm._pesquisa_acomp_json(a));
end $function$;

-- diagnostico
create or replace function rtm.diagnostico()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_dev uuid := rtm._meu_dev();
  v_coord uuid := rtm._meu_coord();
  v_pub rtm.roteiros_publicados;
begin
  if v_dev is null and v_coord is null then
    raise exception 'Sem acesso ao RTM: esta conta nao e de um desenvolvedor nem de um coordenador.';
  end if;
  -- desenvolvedor: o roteiro em uso da primeira categoria dele
  select p.* into v_pub from rtm.roteiros_publicados p
   where p.em_uso and p.categoria_id = (select l.categoria_id from rtm.vinculos l join rtm.categorias k on k.id = l.categoria_id
                                         where l.desenvolvedor_id = v_dev and l.fim is null order by k.ordem limit 1);
  return jsonb_build_object('ok', true,
    'versao', (select valor from rtm.app_meta where chave = 'versao_schema'),
    'servidor', now(),
    'papel', case when v_dev is not null then 'desenvolvedor' else 'coordenador' end,
    'roteiroEmUso', v_pub.versao,
    'visitas', case when v_dev is not null
                    then (select count(*) from rtm.visitas where desenvolvedor_id = v_dev)
                    else (select count(*) from rtm.visitas) end);
end $function$;

-- ============================================================================
-- 7. QUEM PODE CHAMAR O QUE
--   As tabelas novas ficam fechadas. As funcoes publicas sao liberadas so para
--   quem esta logado; os ajudantes ninguem chama de fora.
-- ============================================================================
revoke all on rtm.categorias, rtm.vinculos from public, anon, authenticated;

revoke execute on function
  rtm._sou_admin(), rtm._cat_portal(text), rtm._cat_escrita(text), rtm._cat_app(text),
  rtm._pode_dev(uuid), rtm._categorias_do_dev(uuid), rtm._proximo_codigo(text)
from public, anon, authenticated;

revoke execute on function
  rtm.estrutura(), rtm.estrutura_salvar(jsonb), rtm.desenvolvedor_criar(text, text, text),
  rtm.sincronizar(text, boolean, text),
  rtm.gravar_visitas(jsonb, text),
  rtm.minhas_visitas(integer, text),
  rtm.minhas_frentes(text),
  rtm.minhas_pesquisas(jsonb, text),
  rtm.minha_pesquisa(text, text),
  rtm.gravar_pesquisas(jsonb, text),
  rtm.desenvolvedores_lista(text),
  rtm.roteiros(text),
  rtm.roteiro_completo(text, text),
  rtm.publicar_roteiro(jsonb, text),
  rtm.visitas_todas(timestamp with time zone, text, integer, text),
  rtm.mensagem_gravar(jsonb, text),
  rtm.mensagens_painel(text),
  rtm.frentes(text),
  rtm.frentes_salvar(jsonb, text),
  rtm.formularios(text),
  rtm.formulario_salvar(jsonb, text),
  rtm.pesquisa_publicar(jsonb, text),
  rtm.pesquisas(text),
  rtm.pesquisa_dados(text, text, timestamp with time zone, text),
  rtm.pesquisa_respostas_do_dia(text, text)
from public, anon;

grant execute on function
  rtm.estrutura(), rtm.estrutura_salvar(jsonb), rtm.desenvolvedor_criar(text, text, text),
  rtm.sincronizar(text, boolean, text),
  rtm.gravar_visitas(jsonb, text),
  rtm.minhas_visitas(integer, text),
  rtm.minhas_frentes(text),
  rtm.minhas_pesquisas(jsonb, text),
  rtm.minha_pesquisa(text, text),
  rtm.gravar_pesquisas(jsonb, text),
  rtm.desenvolvedores_lista(text),
  rtm.roteiros(text),
  rtm.roteiro_completo(text, text),
  rtm.publicar_roteiro(jsonb, text),
  rtm.visitas_todas(timestamp with time zone, text, integer, text),
  rtm.mensagem_gravar(jsonb, text),
  rtm.mensagens_painel(text),
  rtm.frentes(text),
  rtm.frentes_salvar(jsonb, text),
  rtm.formularios(text),
  rtm.formulario_salvar(jsonb, text),
  rtm.pesquisa_publicar(jsonb, text),
  rtm.pesquisas(text),
  rtm.pesquisa_dados(text, text, timestamp with time zone, text),
  rtm.pesquisa_respostas_do_dia(text, text)
to authenticated;

-- ============================================================================
-- 8. AUTOTESTE (um ensaio desfeito logo em seguida)
--   O ensaio roda dentro de um bloco que termina sempre com um erro proposital:
--   e esse erro que desfaz tudo o que o ensaio gravou. Se o erro for outro, o
--   arquivo inteiro para e nada e alterado.
--   Usa a conta do primeiro administrador geral e a de um desenvolvedor que ja
--   entrou no app alguma vez e ainda nao tem posicao (dc1, por exemplo).
-- ============================================================================
do $$
declare
  v_coord_auth uuid;
  v_coord uuid;
  v_dev_auth uuid;
  v_dev uuid;
  v_login text;
  v_vaga text;
  v_ok boolean;
  j jsonb;
  v_res text;
  v_cnpj constant text := '11222333000181';
begin
  select c.auth_id, c.id into v_coord_auth, v_coord from rtm.coordenadores c
   where c.ativo and c.admin and c.auth_id is not null order by c.criado_em limit 1;
  select d.auth_id, d.id, d.login into v_dev_auth, v_dev, v_login from rtm.desenvolvedores d
   where d.ativo and d.auth_id is not null
     and not exists (select 1 from rtm.vinculos l where l.desenvolvedor_id = d.id and l.fim is null)
   order by d.ordem limit 1;

  if v_coord_auth is null or v_dev_auth is null then
    v_res := 'NAO RODOU: falta um administrador ou um desenvolvedor sem posicao com conta ligada';
  else
    begin
      -- --------------------------------------------- administrador geral
      perform set_config('request.jwt.claim.sub', v_coord_auth::text, true);
      j := rtm.quem_sou();
      if j ->> 'perfil' <> 'admin' or j ->> 'papel' <> 'coordenador' then
        raise exception 'quem_sou devia dizer papel coordenador e perfil admin (veio %)', j;
      end if;
      j := rtm.estrutura();
      if jsonb_array_length(j -> 'categorias') < 5 then raise exception 'estrutura devia trazer as 5 categorias'; end if;

      -- preenche a primeira vaga de SSD com o desenvolvedor do ensaio
      select l.id::text into v_vaga from rtm.vinculos l
       where l.categoria_id = 'ssd' and l.fim is null and l.desenvolvedor_id is null
       order by length(l.codigo), l.codigo limit 1;
      if v_vaga is null then
        j := rtm.estrutura_salvar(jsonb_build_object('tipo', 'nova_posicao', 'categoria', 'ssd'));
        select l.id::text into v_vaga from rtm.vinculos l
         where l.categoria_id = 'ssd' and l.fim is null and l.desenvolvedor_id is null limit 1;
      end if;
      j := rtm.estrutura_salvar(jsonb_build_object('tipo', 'preencher', 'vinculo', v_vaga, 'pessoa', 'd:' || v_dev));
      if not exists (select 1 from jsonb_array_elements((rtm.desenvolvedores_lista('ssd')) -> 'desenvolvedores') x
                      where x ->> 'login' = v_login) then
        raise exception 'o desenvolvedor do ensaio devia aparecer na Equipe de SSD';
      end if;
      if exists (select 1 from jsonb_array_elements((rtm.desenvolvedores_lista('digital')) -> 'desenvolvedores') x
                  where x ->> 'login' = v_login) then
        raise exception 'o desenvolvedor do ensaio nao devia aparecer na Equipe de Digital';
      end if;

      -- publica um roteiro em SSD; na Visao geral tem que ser recusado
      j := rtm.publicar_roteiro(jsonb_build_object('versao', 'AUTOTESTE-r08', 'logins', jsonb_build_array(v_login),
             'devs', jsonb_build_array('Ensaio'), 'porDia', 1,
             'clientes', jsonb_build_array(jsonb_build_object('cnpj', v_cnpj, 'dev', 0, 'dia', 1, 'seq', 1, 'nome', 'AUTOTESTE r08'))),
             'ssd');
      v_ok := false;
      begin
        perform rtm.publicar_roteiro(jsonb_build_object('versao', 'AUTOTESTE-r08b', 'logins', jsonb_build_array(v_login),
          'clientes', jsonb_build_array(jsonb_build_object('cnpj', v_cnpj, 'dev', 0, 'dia', 1))), 'todas');
      exception when others then v_ok := true;
      end;
      if not v_ok then raise exception 'publicar na Visao geral devia ser recusado'; end if;
      if not exists (select 1 from jsonb_array_elements((rtm.roteiros('ssd')) -> 'roteiros') x
                      where x ->> 'versao' = 'AUTOTESTE-r08' and (x ->> 'emUso')::boolean) then
        raise exception 'o roteiro do ensaio devia estar em uso em SSD';
      end if;
      if exists (select 1 from jsonb_array_elements((rtm.roteiros('digital')) -> 'roteiros') x
                  where x ->> 'versao' = 'AUTOTESTE-r08') then
        raise exception 'o roteiro de SSD nao devia aparecer em Digital';
      end if;

      -- --------------------------------------------- desenvolvedor
      perform set_config('request.jwt.claim.sub', v_dev_auth::text, true);
      j := rtm.quem_sou();
      if not exists (select 1 from jsonb_array_elements(j -> 'categorias') x where x ->> 'id' = 'ssd') then
        raise exception 'quem_sou do desenvolvedor devia trazer a categoria SSD (veio %)', j;
      end if;
      j := rtm.sincronizar(null, false, 'ssd');
      if j -> 'plano' ->> 'versao' is distinct from 'AUTOTESTE-r08' then
        raise exception 'sincronizar em SSD devia trazer o roteiro do ensaio';
      end if;
      j := rtm.sincronizar(null, false, null);   -- app antigo: a primeira categoria dele
      if j ->> 'categoria' <> 'ssd' then raise exception 'sem categoria, o app antigo devia cair em SSD'; end if;
      v_ok := false;
      begin
        perform rtm.sincronizar(null, false, 'digital');
      exception when others then v_ok := true;
      end;
      if not v_ok then raise exception 'sincronizar numa categoria que nao e dele devia ser recusado'; end if;
      j := rtm.gravar_visitas(jsonb_build_array(jsonb_build_object('cnpj', v_cnpj, 'nome', 'AUTOTESTE r08',
             'data', '01/12/2026', 'hora', '10:00')), 'ssd');
      if (j ->> 'gravadas')::int <> 1 then raise exception 'a visita do ensaio devia ser gravada (veio %)', j; end if;

      -- --------------------------------------------- de volta ao administrador
      perform set_config('request.jwt.claim.sub', v_coord_auth::text, true);
      if (rtm.visitas_todas(null, null, 5000, 'ssd') -> 'visitas') @> jsonb_build_array(jsonb_build_object('cnpj', v_cnpj)) is not true then
        raise exception 'a visita do ensaio devia aparecer em SSD';
      end if;
      if (rtm.visitas_todas(null, null, 5000, 'digital') -> 'visitas') @> jsonb_build_array(jsonb_build_object('cnpj', v_cnpj)) then
        raise exception 'a visita de SSD nao devia aparecer em Digital';
      end if;

      -- --------------------------------------------- responsavel (o mesmo coordenador, sem ser administrador)
      update rtm.coordenadores set admin = false where id = v_coord;
      update rtm.categorias set responsavel_id = v_coord where id = 'still';
      update rtm.categorias set responsavel_id = null where id <> 'still' and responsavel_id = v_coord;
      if rtm.quem_sou() ->> 'perfil' <> 'responsavel' then raise exception 'quem_sou devia dizer perfil responsavel'; end if;
      perform rtm.pesquisas('still');
      v_ok := false;
      begin
        perform rtm.pesquisas('ssd');
      exception when others then v_ok := true;
      end;
      if not v_ok then raise exception 'o responsavel de STILL nao devia ver SSD'; end if;
      v_ok := false;
      begin
        perform rtm.estrutura_salvar(jsonb_build_object('tipo', 'nova_posicao', 'categoria', 'still'));
      exception when others then v_ok := true;
      end;
      if not v_ok then raise exception 'so o administrador geral devia mudar a estrutura'; end if;
      v_ok := false;
      begin
        perform rtm.desenvolvedor_salvar(v_login, 'Nome trocado', null);
      exception when others then v_ok := true;
      end;
      if not v_ok then raise exception 'o responsavel de STILL nao devia mudar alguem de SSD'; end if;

      raise exception 'AUTOTESTE_OK';
    exception when others then
      -- chegar aqui desfaz tudo o que o ensaio gravou
      if sqlerrm <> 'AUTOTESTE_OK' then
        raise exception 'PARE AQUI: o autoteste do r08 falhou (%). Nada foi alterado.', sqlerrm;
      end if;
      v_res := 'passou em ' || to_char(now() at time zone 'America/Sao_Paulo', 'DD/MM/YYYY HH24:MI');
    end;
  end if;

  if exists (select 1 from rtm.roteiros_publicados where versao like 'AUTOTESTE-r08%')
     or exists (select 1 from rtm.visitas where nome = 'AUTOTESTE r08') then
    raise exception 'PARE AQUI: sobrou linha do autoteste do r08. Nada foi alterado.';
  end if;
  if v_coord is not null and not exists (select 1 from rtm.coordenadores where id = v_coord and admin) then
    raise exception 'PARE AQUI: o administrador nao ficou como estava depois do autoteste do r08. Nada foi alterado.';
  end if;

  insert into rtm.app_meta (chave, valor) values ('r08_autoteste', v_res)
  on conflict (chave) do update set valor = excluded.valor, ajustado_em = now();
end $$;

update rtm.app_meta set valor = 'r08', ajustado_em = now() where chave = 'versao_schema';

commit;

-- ============================================================================
-- CONFERENCIA (o Supabase mostra so este resultado)
-- ============================================================================
select item, resultado from (
  select 1 as o, 'tabela rtm.' || c.relname as item,
         case when c.relrowsecurity
                   and not has_table_privilege('authenticated', c.oid, 'select')
                   and not has_table_privilege('anon', c.oid, 'select')
                   and not exists (select 1 from pg_policies p where p.schemaname = 'rtm' and p.tablename = c.relname)
              then 'fechada' else 'ATENCAO: aberta' end as resultado
    from pg_class c join pg_namespace n on n.oid = c.relnamespace
   where n.nspname = 'rtm' and c.relkind = 'r' and c.relname in ('categorias', 'vinculos')
  union all
  select 2, 'categoria ' || k.ordem || ' ' || k.nome,
         coalesce('responsavel: ' || c.nome, 'responsavel a definir (pelo portal)') || ' | ' ||
         (select count(*) from rtm.vinculos l where l.categoria_id = k.id and l.fim is null) || ' posicoes, ' ||
         (select count(*) from rtm.vinculos l where l.categoria_id = k.id and l.fim is null and l.desenvolvedor_id is null) || ' a confirmar'
    from rtm.categorias k left join rtm.coordenadores c on c.id = k.responsavel_id
  union all
  select 3, 'administradores gerais',
         (select count(*)::text || coalesce(' (' || string_agg(c.nome, ', ' order by c.criado_em) || ')', '')
            from rtm.coordenadores c where c.ativo and c.admin)
  union all
  select 4, 'desenvolvedores novos sem conta de acesso',
         (select count(*)::text || coalesce(' (' || string_agg(d.login, ', ' order by d.ordem) || ')', '')
            from rtm.desenvolvedores d
           where exists (select 1 from rtm.vinculos l where l.desenvolvedor_id = d.id and l.fim is null)
             and not exists (select 1 from auth.users u where lower(u.email) = d.email))
  union all
  select 5, 'funcoes com a categoria, liberadas so para quem esta logado',
         (select count(*)::text || ' de 25' from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'rtm' and has_function_privilege('authenticated', p.oid, 'execute')
             and not has_function_privilege('anon', p.oid, 'execute')
             and (pg_get_function_identity_arguments(p.oid) like '%p_categoria text%'
                  or p.proname in ('estrutura', 'estrutura_salvar')))
  union all
  select 6, 'funcoes antigas que sobraram sem a categoria',
         (select count(*)::text from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'rtm'
             and p.proname in ('sincronizar', 'gravar_visitas', 'minhas_visitas', 'minhas_frentes', 'minhas_pesquisas', 'minha_pesquisa', 'gravar_pesquisas', 'desenvolvedores_lista', 'roteiros', 'roteiro_completo', 'publicar_roteiro', 'visitas_todas', 'mensagem_gravar', 'mensagens_painel', 'frentes', 'frentes_salvar', 'formularios', 'formulario_salvar', 'pesquisa_publicar', 'pesquisas', 'pesquisa_dados', 'pesquisa_respostas_do_dia', 'desenvolvedor_criar')
             and pg_get_function_identity_arguments(p.oid) not like '%p_categoria text%')
  union all
  select 7, 'ajudantes que ninguem chama de fora',
         (select count(*)::text || ' de 7' from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'rtm'
             and p.proname in ('_sou_admin', '_cat_portal', '_cat_escrita', '_cat_app', '_pode_dev', '_categorias_do_dev', '_proximo_codigo')
             and not has_function_privilege('authenticated', p.oid, 'execute')
             and not has_function_privilege('anon', p.oid, 'execute'))
  union all
  select 8, 'funcoes do rtm liberadas sem login',
         (select count(*)::text from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'rtm' and has_function_privilege('anon', p.oid, 'execute'))
  union all
  select 9, 'modulo antigo (sem categoria, fora do portal novo)',
         (select count(*) from rtm.visitas where categoria_id is null) || ' visitas, ' ||
         (select count(*) from rtm.roteiros_publicados where categoria_id is null) || ' roteiros, ' ||
         (select count(*) from rtm.pesquisas where categoria_id is null) || ' pesquisas, ' ||
         (select count(*) from rtm.mensagens where categoria_id is null) || ' mensagens'
  union all
  select 10, 'autoteste', coalesce((select valor from rtm.app_meta where chave = 'r08_autoteste'), 'ATENCAO: nao rodou')
  union all
  select 11, 'versao do esquema', (select valor from rtm.app_meta where chave = 'versao_schema')
) x
order by o, item;
