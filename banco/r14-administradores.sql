-- ============================================================================
-- RTM - DESENVOLVEDORES COMERCIAIS - r14 ADMINISTRADOR MASTER
-- Rodar no SQL Editor do Supabase, inteiro, DEPOIS do r13.
-- Pode rodar de novo sem problema.
--
-- O QUE ESTE ARQUIVO FAZ
--   1. Marca um administrador como master (o primeiro administrador geral).
--      So existe um master, e ninguem o remove pelo portal.
--   2. Funcoes do portal: admins (lista) e admin_salvar (adiciona e remove).
--      So o master adiciona ou remove administradores.
--   Remover um administrador nao apaga nada do que ele fez. Se ele ainda for
--   responsavel ou gestor de uma categoria, continua so com ela; se nao for,
--   perde o acesso ao portal.
-- ============================================================================

do $$
begin
  if to_regclass('rtm.app_meta') is null
     or not exists (select 1 from rtm.app_meta where chave = 'versao_schema' and valor in ('r13', 'r14')) then
    raise exception 'PARE AQUI: rode os arquivos em ordem, ate o r13, antes deste. Nada foi alterado.';
  end if;
end $$;

begin;

alter table rtm.coordenadores add column if not exists master boolean not null default false;
create unique index if not exists coordenadores_um_master on rtm.coordenadores (master) where master;
update rtm.coordenadores set master = true
 where not exists (select 1 from rtm.coordenadores m where m.master)
   and id = (select c.id from rtm.coordenadores c where c.ativo and c.admin order by c.criado_em limit 1);

create or replace function rtm._sou_master() returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from rtm.coordenadores c
                  where c.auth_id = auth.uid() and c.ativo and c.admin and c.master)
$$;

create or replace function rtm.admins() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  if not rtm._sou_admin() then raise exception 'So os administradores veem esta lista.'; end if;
  return jsonb_build_object('ok', true, 'podeMudar', rtm._sou_master(),
    'admins', coalesce((select jsonb_agg(jsonb_build_object('id', 'c:' || c.id, 'nome', c.nome, 'email', c.email,
                 'cargo', coalesce(c.cargo, ''), 'master', c.master, 'entrou', c.auth_id is not null)
                 order by c.master desc, c.nome)
              from rtm.coordenadores c where c.ativo and c.admin), '[]'::jsonb));
end $$;

create or replace function rtm.admin_salvar(p_acao jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  c rtm.coordenadores;
  v_tipo text := rtm._t(p_acao, 'tipo');
  v_pes text := rtm._t(p_acao, 'pessoa');
  v_nova jsonb := case when jsonb_typeof(p_acao -> 'nova') = 'object' then p_acao -> 'nova' end;
  v_email text;
  v_nome text;
  extra jsonb := '{}'::jsonb;
begin
  if not rtm._sou_master() then
    raise exception 'So o administrador master adiciona ou remove administradores.';
  end if;

  if v_tipo = 'admin' then
    if v_pes is not null then
      if v_pes not like 'c:%' then
        raise exception 'Escolha uma pessoa que usa o portal. Para um desenvolvedor virar administrador, cadastre como pessoa nova, com outro e-mail.';
      end if;
      select * into c from rtm.coordenadores where 'c:' || id = v_pes and ativo;
      if c.id is null then raise exception 'Pessoa nao encontrada.'; end if;
    elsif v_nova is not null then
      v_nome := left(btrim(regexp_replace(coalesce(v_nova ->> 'nome', ''), '\s+', ' ', 'g')), 80);
      if length(v_nome) < 3 then raise exception 'Escreva o nome completo (pelo menos 3 letras).'; end if;
      v_email := lower(btrim(coalesce(v_nova ->> 'email', '')));
      if v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then raise exception 'E-mail invalido (%).', v_email; end if;
      if exists (select 1 from rtm.desenvolvedores x where x.email = v_email) then
        raise exception 'O e-mail % ja e de um desenvolvedor (login do app). Use outro e-mail para o portal.', v_email;
      end if;
      select * into c from rtm.coordenadores where email = v_email;
      if c.id is null then
        if exists (select 1 from auth.users u where lower(u.email) = v_email) then
          raise exception 'Ja existe no Supabase uma conta com o e-mail %, que nao foi criada pelo portal. Apague essa conta em Authentication > Users ou use outro e-mail.', v_email;
        end if;
        insert into rtm.coordenadores (email, nome, cargo)
        values (v_email, v_nome, left(nullif(btrim(coalesce(v_nova ->> 'cargo', '')), ''), 60)) returning * into c;
      end if;
    else
      raise exception 'Escolha uma pessoa.';
    end if;
    update rtm.coordenadores set admin = true, ativo = true where id = c.id;
    extra := jsonb_build_object('email', c.email,
      'contaCriada', c.auth_id is not null or exists (select 1 from auth.users u where lower(u.email) = c.email));

  elsif v_tipo = 'admin_sai' then
    select * into c from rtm.coordenadores where 'c:' || id = v_pes and ativo and admin;
    if c.id is null then raise exception 'Administrador nao encontrado.'; end if;
    if c.master then raise exception 'O administrador master nao pode ser removido.'; end if;
    update rtm.coordenadores set admin = false,
           ativo = exists (select 1 from rtm.categorias k where k.responsavel_id = c.id)
                or exists (select 1 from rtm.gestores_categoria g where g.coordenador_id = c.id)
     where id = c.id;
  else
    raise exception 'Acao desconhecida.';
  end if;
  return rtm.estrutura() || jsonb_build_object('admins', rtm.admins()) || extra;
end $$;

revoke execute on function rtm._sou_master(), rtm.admins(), rtm.admin_salvar(jsonb) from public, anon, authenticated;
grant execute on function rtm.admins(), rtm.admin_salvar(jsonb) to authenticated;

update rtm.app_meta set valor = 'r14', ajustado_em = now() where chave = 'versao_schema';
notify pgrst, 'reload schema';

commit;

-- CONFERENCIA
select 'administrador master' as item, (select nome || ' (' || email || ')' from rtm.coordenadores where master) as resultado
union all
select 'versao do esquema (esperado: r14)', (select valor from rtm.app_meta where chave = 'versao_schema');
