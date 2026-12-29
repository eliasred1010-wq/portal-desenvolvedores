-- ============================================================================
-- RTM - DESENVOLVEDORES COMERCIAIS - r03 FOTOS E BASE
-- Rodar no SQL Editor do Supabase do merch, inteiro, DEPOIS do r02.
-- Pode rodar de novo sem problema.
--
-- O QUE ESTE ARQUIVO FAZ
--   Cria duas pastas PRIVADAS no Storage (sem login nao se ve nada, nem com
--   o link):
--
--   rtm-fotos   fotos das visitas e imagens das mensagens
--               visitas/<login>/<arquivo>   foto da visita (ex.: visitas/dc1/...)
--               mensagens/<arquivo>         imagem de mensagem do coordenador
--               - o desenvolvedor envia so na pasta dele e ve so a pasta
--                 dele e as imagens das mensagens;
--               - o coordenador ve tudo e envia as imagens das mensagens;
--               - ate 2 MB por arquivo, so imagem (jpeg, webp, png).
--
--   rtm-base    a base de estabelecimentos e de clientes BAND do painel
--               - so o coordenador le e envia (e pode trocar o arquivo
--                 por uma versao nova com o mesmo nome);
--               - ate 50 MB por arquivo, so JSON ou JSON compactado (.gz).
--
--   Ninguem apaga nada destas pastas pelo app ou pelo painel: foto de
--   visita e prova. Limpeza, se um dia precisar, e feita por voce no
--   proprio Supabase.
--
-- O QUE ESTE ARQUIVO NAO FAZ
--   Nao mexe na pasta "fotos" do merch nem nas regras dela. As regras novas
--   so valem para rtm-fotos e rtm-base.
-- ============================================================================

do $$
begin
  if to_regprocedure('rtm.quem_sou()') is null then
    raise exception 'PARE AQUI: rode o r02-seguranca antes deste arquivo. Nada foi alterado.';
  end if;
end $$;

begin;

-- ============================ AS DUAS PASTAS ============================
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('rtm-fotos', 'rtm-fotos', false, 2097152,
        array['image/jpeg', 'image/webp', 'image/png'])
on conflict (id) do update set
  public = false,
  file_size_limit = excluded.file_size_limit,
  allowed_mime_types = excluded.allowed_mime_types;

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('rtm-base', 'rtm-base', false, 52428800,
        array['application/json', 'application/gzip', 'application/x-gzip'])
on conflict (id) do update set
  public = false,
  file_size_limit = excluded.file_size_limit,
  allowed_mime_types = excluded.allowed_mime_types;

-- ============================ QUEM PODE O QUE ============================
-- Uma funcao so decide tudo, para as regras ficarem curtas e iguais.
-- Responde apenas sim/nao sobre a propria conta de quem chama.
--   p_acao: 'ler', 'enviar' ou 'trocar'
create or replace function rtm.storage_pode(p_bucket text, p_nome text, p_acao text)
returns boolean
language plpgsql stable security definer set search_path = '' as $$
declare
  v_coord boolean := rtm._meu_coord() is not null;
  v_login text;
  partes text[] := string_to_array(coalesce(p_nome, ''), '/');
  n int := coalesce(array_length(string_to_array(coalesce(p_nome, ''), '/'), 1), 0);
begin
  if auth.uid() is null then return false; end if;
  -- nada de ".." nem pedaco vazio no caminho
  if n = 0 or '' = any(partes) or '..' = any(partes) or '.' = any(partes) then return false; end if;

  select d.login into v_login from rtm.desenvolvedores d
   where d.auth_id = auth.uid() and d.ativo;

  if p_bucket = 'rtm-fotos' then
    if p_acao = 'ler' then
      return v_coord
          or (v_login is not null and n >= 3 and partes[1] = 'visitas' and partes[2] = v_login)
          or (v_login is not null and n >= 2 and partes[1] = 'mensagens');
    elsif p_acao = 'enviar' then
      return (v_login is not null and n = 3 and partes[1] = 'visitas' and partes[2] = v_login)
          or (v_coord and n = 2 and partes[1] = 'mensagens');
    end if;
    return false;   -- foto nao se troca

  elsif p_bucket = 'rtm-base' then
    return v_coord and p_acao in ('ler', 'enviar', 'trocar');
  end if;

  return false;
end $$;

revoke execute on function rtm.storage_pode(text, text, text) from public, anon;
grant execute on function rtm.storage_pode(text, text, text) to authenticated;

-- ============================ REGRAS NO STORAGE ============================
-- Nomes com "rtm_" para nunca se confundir com as do merch.
drop policy if exists rtm_le     on storage.objects;
drop policy if exists rtm_envia  on storage.objects;
drop policy if exists rtm_troca  on storage.objects;

create policy rtm_le on storage.objects for select to authenticated
  using (bucket_id in ('rtm-fotos', 'rtm-base')
         and rtm.storage_pode(bucket_id, name, 'ler'));

create policy rtm_envia on storage.objects for insert to authenticated
  with check (bucket_id in ('rtm-fotos', 'rtm-base')
              and rtm.storage_pode(bucket_id, name, 'enviar'));

-- Trocar arquivo (enviar de novo com o mesmo nome): so a base, so o coordenador.
create policy rtm_troca on storage.objects for update to authenticated
  using (bucket_id = 'rtm-base' and rtm.storage_pode(bucket_id, name, 'trocar'))
  with check (bucket_id = 'rtm-base' and rtm.storage_pode(bucket_id, name, 'trocar'));

update rtm.app_meta set valor = 'r03', ajustado_em = now() where chave = 'versao_schema';

commit;

-- ============================================================================
-- CONFERENCIA (o Supabase mostra so este resultado)
-- Esperado: as duas pastas "privada"; 3 regras do rtm; a pasta "fotos" do
-- merch continua com as regras dela; versao r03.
-- ============================================================================
select item, resultado from (
  select 1 as o, 'pasta ' || b.id as item,
         case when b.public then 'ATENCAO: publica' else 'privada' end
         || ', ate ' || (b.file_size_limit / 1048576) || ' MB' as resultado
    from storage.buckets b where b.id in ('rtm-fotos', 'rtm-base')
  union all
  select 2, 'regras do rtm no Storage',
         (select count(*)::text from pg_policies
           where schemaname = 'storage' and tablename = 'objects' and policyname like 'rtm\_%')
  union all
  select 3, 'regras da pasta fotos do merch (nao mexidas)',
         (select coalesce(string_agg(policyname, ', ' order by policyname), 'nenhuma') from pg_policies
           where schemaname = 'storage' and tablename = 'objects' and policyname like 'fotos\_%')
  union all
  select 4, 'versao do esquema rtm', (select valor from rtm.app_meta where chave = 'versao_schema')
) x
order by o, item;
