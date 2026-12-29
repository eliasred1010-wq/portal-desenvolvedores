-- ============================================================================
-- RTM - DESENVOLVEDORES COMERCIAIS - r13 MAIS DE UM GESTOR POR CATEGORIA
-- Rodar no SQL Editor do Supabase, inteiro, DEPOIS do r12.
-- Pode rodar de novo sem problema, enquanto o proximo arquivo nao tiver sido rodado.
--
-- ARQUIVO RECRIADO em 28/12/2026 a partir do que as telas do portal 2.5.0 e do
-- app 3.3.0 pedem ao banco. Nao e o arquivo original, que nao veio no pacote.
--
-- O QUE ESTE ARQUIVO FAZ
--   1. Cria rtm.gestores_categoria: quem mais, alem do responsavel, ve e mexe numa
--      categoria no portal.
--   2. Funcoes do portal: gestores e gestor_salvar (Equipe). So o responsavel pela
--      categoria e o administrador geral adicionam ou removem.
--   3. Troca 5 funcoes do r08/r09 para reconhecer os gestores.
--   Remover um gestor nao apaga nada do que ele fez.
-- ============================================================================

do $$
begin
  if to_regclass('rtm.app_meta') is null
     or not exists (select 1 from rtm.app_meta where chave = 'versao_schema' and valor in ('r12', 'r13')) then
    raise exception 'PARE AQUI: rode os arquivos em ordem, ate o r12, antes deste. Nada foi alterado.';
  end if;
end $$;

begin;

create table if not exists rtm.gestores_categoria (
  categoria_id   text not null references rtm.categorias(id),
  coordenador_id uuid not null references rtm.coordenadores(id),
  criado_em      timestamptz not null default now(),
  criado_por     uuid references rtm.coordenadores(id),
  primary key (categoria_id, coordenador_id)
);
alter table rtm.gestores_categoria enable row level security;

-- quem chama cuida desta categoria? (responsavel ou gestor)
create or replace function rtm._gere_cat(p_cat text) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from rtm.categorias k where k.id = p_cat and k.responsavel_id = rtm._meu_coord())
      or exists (select 1 from rtm.gestores_categoria g where g.categoria_id = p_cat and g.coordenador_id = rtm._meu_coord())
$$;

-- poe uma pessoa (ja cadastrada ou nova) como gestora. Quem chama ja foi conferido.
create or replace function rtm._gestor_por(p_cat text, p_pessoa text, p_nova jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  c rtm.coordenadores;
  v_email text;
  v_nome text;
  v_conta boolean;
begin
  if p_pessoa is not null then
    if p_pessoa not like 'c:%' then
      raise exception 'Escolha uma pessoa que usa o portal. Para um desenvolvedor virar gestor, cadastre como pessoa nova, com outro e-mail.';
    end if;
    select * into c from rtm.coordenadores where 'c:' || id = p_pessoa and ativo;
    if c.id is null then raise exception 'Pessoa nao encontrada.'; end if;
  elsif p_nova is not null then
    v_nome := left(btrim(regexp_replace(coalesce(p_nova ->> 'nome', ''), '\s+', ' ', 'g')), 80);
    if length(v_nome) < 3 then raise exception 'Escreva o nome completo (pelo menos 3 letras).'; end if;
    v_email := lower(btrim(coalesce(p_nova ->> 'email', '')));
    if v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then raise exception 'E-mail invalido (%).', v_email; end if;
    if exists (select 1 from rtm.desenvolvedores x where x.email = v_email) then
      raise exception 'O e-mail % ja e de um desenvolvedor (login do app). Use outro e-mail para o portal.', v_email;
    end if;
    select * into c from rtm.coordenadores where email = v_email;
    if c.id is null then
      -- conta que ninguem cadastrou aqui: pode ser de outra pessoa que se antecipou
      if exists (select 1 from auth.users u where lower(u.email) = v_email) then
        raise exception 'Ja existe no Supabase uma conta com o e-mail %, que nao foi criada pelo portal. Apague essa conta em Authentication > Users ou use outro e-mail.', v_email;
      end if;
      insert into rtm.coordenadores (email, nome, cargo)
      values (v_email, v_nome, left(nullif(btrim(coalesce(p_nova ->> 'cargo', '')), ''), 60)) returning * into c;
    elsif not c.ativo then
      raise exception 'O acesso de % ao portal esta desativado. Fale com o administrador geral.', v_email;
    end if;
  else
    raise exception 'Escolha uma pessoa.';
  end if;
  if exists (select 1 from rtm.categorias k where k.id = p_cat and k.responsavel_id = c.id) then
    raise exception '% ja e o responsavel por esta categoria.', c.nome;
  end if;
  insert into rtm.gestores_categoria (categoria_id, coordenador_id, criado_por)
  values (p_cat, c.id, rtm._meu_coord()) on conflict do nothing;
  v_conta := c.auth_id is not null or exists (select 1 from auth.users u where lower(u.email) = c.email);
  return jsonb_build_object('email', c.email, 'contaCriada', v_conta);
end $$;

create or replace function rtm._cat_portal(p_categoria text) returns text
language plpgsql stable security definer set search_path = '' as $$
declare
  v_coord uuid := rtm._exige_coord();
  v text := nullif(lower(btrim(coalesce(p_categoria, ''))), '');
begin
  if v is null or v = 'todas' then
    if rtm._sou_admin() then return 'todas'; end if;
    select k.id into v from rtm.categorias k where rtm._gere_cat(k.id) order by k.ordem limit 1;
    if v is null then
      raise exception 'Esta conta ainda nao e responsavel por nenhuma categoria. Fale com o administrador geral.';
    end if;
    return v;
  end if;
  if not exists (select 1 from rtm.categorias k where k.id = v) then
    raise exception 'Categoria % nao existe.', v;
  end if;
  if not rtm._sou_admin() and not rtm._gere_cat(v) then
    raise exception 'Sem acesso a categoria %.', v;
  end if;
  return v;
end $$;

create or replace function rtm._pode_dev(p_dev uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select rtm._sou_admin()
      or exists (select 1 from rtm.vinculos l 
                  where l.desenvolvedor_id = p_dev and l.fim is null and rtm._gere_cat(l.categoria_id))
$$;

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
                               where rtm._gere_cat(k.id)), '[]'::jsonb),
      'precisaCriarSenha', false);
  end if;

  raise exception 'Sem acesso ao RTM: esta conta nao e de um desenvolvedor nem de um coordenador.';
end $function$;

create or replace function rtm.estrutura() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform rtm._exige_coord();
  return jsonb_build_object('ok', true,
    'categorias', coalesce((select jsonb_agg(jsonb_build_object(
        'id', k.id, 'nome', k.nome, 'prefixo', k.prefixo, 'cor', k.cor, 'ordem', k.ordem, 'config', k.config,
        'responsavel', case when k.responsavel_id is not null then 'c:' || k.responsavel_id end,
        'gestores', coalesce((select jsonb_agg('c:' || g.coordenador_id order by g.criado_em)
                                from rtm.gestores_categoria g where g.categoria_id = k.id), '[]'::jsonb)) order by k.ordem)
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

  elsif v_tipo = 'gestor' then
    if k.id is null then raise exception 'Diga a categoria.'; end if;
    extra := rtm._gestor_por(k.id, v_pes, v_nova);

  elsif v_tipo = 'gestor_sai' then
    if k.id is null then raise exception 'Diga a categoria.'; end if;
    delete from rtm.gestores_categoria where categoria_id = k.id and 'c:' || coordenador_id = v_pes;
    if not found then raise exception 'Esta pessoa nao e gestora desta categoria.'; end if;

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

create or replace function rtm.gestores(p_categoria text default null) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v_cat text := rtm._cat_portal(p_categoria);
begin
  return jsonb_build_object('ok', true,
    'podeMudar', v_cat <> 'todas' and (rtm._sou_admin() or exists (select 1 from rtm.categorias k
                   where k.id = v_cat and k.responsavel_id = rtm._meu_coord())),
    'responsavel', (select jsonb_build_object('nome', c.nome, 'email', c.email, 'cargo', coalesce(c.cargo, ''))
                      from rtm.categorias k join rtm.coordenadores c on c.id = k.responsavel_id where k.id = v_cat),
    'gestores', coalesce((select jsonb_agg(jsonb_build_object('id', 'c:' || c.id, 'nome', c.nome, 'email', c.email,
                             'cargo', coalesce(c.cargo, ''), 'entrou', c.auth_id is not null) order by g.criado_em)
                            from rtm.gestores_categoria g join rtm.coordenadores c on c.id = g.coordenador_id
                           where g.categoria_id = v_cat), '[]'::jsonb));
end $$;

create or replace function rtm.gestor_salvar(p_acao jsonb, p_categoria text default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_cat text := rtm._cat_escrita(p_categoria);
  v_tipo text := rtm._t(p_acao, 'tipo');
begin
  if not rtm._sou_admin() and not exists (select 1 from rtm.categorias k
        where k.id = v_cat and k.responsavel_id = rtm._meu_coord()) then
    raise exception 'So o responsavel pela categoria ou o administrador geral muda os gestores.';
  end if;
  if v_tipo = 'gestor' then
    return jsonb_build_object('ok', true) || rtm._gestor_por(v_cat, rtm._t(p_acao, 'pessoa'),
             case when jsonb_typeof(p_acao -> 'nova') = 'object' then p_acao -> 'nova' end);
  elsif v_tipo = 'gestor_sai' then
    delete from rtm.gestores_categoria where categoria_id = v_cat and 'c:' || coordenador_id = rtm._t(p_acao, 'id');
    if not found then raise exception 'Esta pessoa nao e gestora desta categoria.'; end if;
    return jsonb_build_object('ok', true);
  end if;
  raise exception 'Acao desconhecida.';
end $$;

-- ============================================================================
-- QUEM PODE CHAMAR O QUE
-- ============================================================================
revoke all on rtm.gestores_categoria from public, anon, authenticated;
revoke execute on function rtm._gere_cat(text), rtm._gestor_por(text, text, jsonb), rtm._cat_portal(text),
  rtm._pode_dev(uuid) from public, anon, authenticated;
revoke execute on function
  rtm.gestores(text),
  rtm.gestor_salvar(jsonb, text),
  rtm.quem_sou(),
  rtm.estrutura(),
  rtm.estrutura_salvar(jsonb)
from public, anon, authenticated;
grant execute on function
  rtm.gestores(text),
  rtm.gestor_salvar(jsonb, text),
  rtm.quem_sou(),
  rtm.estrutura(),
  rtm.estrutura_salvar(jsonb)
to authenticated;

update rtm.app_meta set valor = 'r13', ajustado_em = now() where chave = 'versao_schema';
notify pgrst, 'reload schema';

commit;

-- ============================================================================
-- CONFERENCIA (o Supabase mostra so este resultado)
-- ============================================================================
select item, resultado from (
select 1 as o, 'tabela rtm.' || c.relname as item,
         case when c.relrowsecurity and not has_table_privilege('authenticated', c.oid, 'select')
                   and not has_table_privilege('anon', c.oid, 'select')
              then 'fechada' else 'ATENCAO: aberta' end as resultado
    from pg_class c join pg_namespace n on n.oid = c.relnamespace
   where n.nspname = 'rtm' and c.relkind = 'r' and c.relname in ('gestores_categoria')
  union all
  select 2 as o, 'funcao ' || p.proname as item,
         case when has_function_privilege('authenticated', p.oid, 'execute')
               and not has_function_privilege('anon', p.oid, 'execute')
              then 'liberada so para quem esta logado' else 'ATENCAO: permissao errada' end as resultado
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'rtm' and p.proname in ('gestores', 'gestor_salvar', 'quem_sou', 'estrutura', 'estrutura_salvar')
  union all
  select 3, 'ajudantes que ninguem chama de fora (esperado: 4)',
         (select count(*)::text from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'rtm' and p.proname in ('_gere_cat', '_gestor_por', '_cat_portal', '_pode_dev')
             and not has_function_privilege('authenticated', p.oid, 'execute'))
  union all
  select 8, 'funcoes do rtm liberadas sem login (esperado: 0)',
         (select count(*)::text from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'rtm' and has_function_privilege('anon', p.oid, 'execute'))
  union all
  select 9, 'versao do esquema (esperado: r13)', (select valor from rtm.app_meta where chave = 'versao_schema')
) x
order by o, item;
