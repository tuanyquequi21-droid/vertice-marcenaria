-- VÉRTICE GESTÃO — clientes centralizados, códigos e aprovação rastreável
-- Seguro para reexecução: preserva cadastros antigos e não exclui clientes duplicados.
begin;

create sequence if not exists public.clientes_codigo_seq start with 100;

alter table public.clientes
  add column if not exists codigo text,
  add column if not exists mesclado_com_id bigint,
  add column if not exists mesclado_em timestamptz;

alter table public.clientes
  drop constraint if exists clientes_mesclado_com_id_fkey;
alter table public.clientes
  add constraint clientes_mesclado_com_id_fkey
  foreign key (mesclado_com_id) references public.clientes(id);

alter table public.orcamentos
  add column if not exists aprovado_por uuid references auth.users(id),
  add column if not exists aprovado_versao integer;

create unique index if not exists clientes_empresa_codigo_uidx
  on public.clientes(empresa_id,codigo) where codigo is not null;

-- A aplicação pode ler o código e o redirecionamento; o RLS continua isolando a empresa.
grant select (codigo,mesclado_com_id) on public.clientes to authenticated;
-- Permite registrar os metadados da aprovação sem ampliar as permissões sobre custos.
grant update (aprovado_por,aprovado_versao) on public.orcamentos to authenticated;

-- Consolida cadastros com o mesmo nome normalizado dentro da mesma empresa, conforme regra definida.
-- Mantém o cadastro mais antigo como principal e redireciona os demais sem apagar dados.
create temporary table _vertice_cliente_merge(old_id bigint primary key, keep_id bigint not null) on commit drop;
insert into _vertice_cliente_merge(old_id,keep_id)
with base as (
  select id,empresa_id,criado_em,
    lower(regexp_replace(trim(coalesce(nome,'')),'[[:space:]]+',' ','g')) nome_norm
  from public.clientes
  where mesclado_com_id is null
), ranked as (
  select id,
    first_value(id) over (partition by empresa_id,nome_norm order by criado_em,id) keep_id,
    count(*) over (partition by empresa_id,nome_norm) qtd
  from base
  where nome_norm<>''
)
select id,keep_id from ranked where qtd>1 and id<>keep_id
on conflict(old_id) do nothing;

-- Consolida referências primeiro; os registros antigos permanecem consultáveis e marcados como mesclados.
update public.orcamentos o set cliente_id=m.keep_id
from _vertice_cliente_merge m where o.cliente_id=m.old_id;
update public.cliente_documentos d set cliente_id=m.keep_id
from _vertice_cliente_merge m where d.cliente_id=m.old_id;
update public.pos_venda p set cliente_id=m.keep_id
from _vertice_cliente_merge m where p.cliente_id=m.old_id;
update public.crm_tarefas t set cliente_id=m.keep_id
from _vertice_cliente_merge m where t.cliente_id=m.old_id;
update public.crm_interacoes i set cliente_id=m.keep_id
from _vertice_cliente_merge m where i.cliente_id=m.old_id;
update public.crm_leads l set cliente_id=m.keep_id
from _vertice_cliente_merge m where l.cliente_id=m.old_id;

-- Consolida os campos de forma determinística: mantém o principal e completa os vazios.
-- Considera também o cadastro principal ao registrar valores divergentes.
with sources as (
  select distinct keep_id, keep_id source_id from _vertice_cliente_merge
  union all
  select keep_id, old_id source_id from _vertice_cliente_merge
), merged as (
  select s.keep_id,
    (array_agg(nullif(btrim(d.telefone), '') order by d.criado_em,d.id) filter (where nullif(btrim(d.telefone), '') is not null))[1] telefone,
    (array_agg(nullif(btrim(d.email), '') order by d.criado_em,d.id) filter (where nullif(btrim(d.email), '') is not null))[1] email,
    (array_agg(nullif(btrim(d.cpf), '') order by d.criado_em,d.id) filter (where nullif(btrim(d.cpf), '') is not null))[1] cpf,
    (array_agg(nullif(btrim(d.cpf_normalizado), '') order by d.criado_em,d.id) filter (where nullif(btrim(d.cpf_normalizado), '') is not null))[1] cpf_normalizado,
    (array_agg(nullif(btrim(d.cep), '') order by d.criado_em,d.id) filter (where nullif(btrim(d.cep), '') is not null))[1] cep,
    (array_agg(nullif(btrim(d.endereco), '') order by d.criado_em,d.id) filter (where nullif(btrim(d.endereco), '') is not null))[1] endereco,
    (array_agg(nullif(btrim(d.numero), '') order by d.criado_em,d.id) filter (where nullif(btrim(d.numero), '') is not null))[1] numero,
    (array_agg(nullif(btrim(d.cidade), '') order by d.criado_em,d.id) filter (where nullif(btrim(d.cidade), '') is not null))[1] cidade,
    (array_agg(nullif(btrim(d.uf), '') order by d.criado_em,d.id) filter (where nullif(btrim(d.uf), '') is not null))[1] uf,
    (array_agg(nullif(btrim(d.complemento), '') order by d.criado_em,d.id) filter (where nullif(btrim(d.complemento), '') is not null))[1] complemento,
    string_agg(distinct nullif(btrim(d.observacoes), ''), E'\\n---\\n' order by nullif(btrim(d.observacoes), '')) filter (where d.id<>s.keep_id and nullif(btrim(d.observacoes), '') is not null) observacoes,
    array_agg(distinct nullif(btrim(d.telefone), '')) filter (where nullif(btrim(d.telefone), '') is not null) telefones,
    array_agg(distinct nullif(btrim(d.email), '')) filter (where nullif(btrim(d.email), '') is not null) emails,
    array_agg(distinct nullif(btrim(d.cpf), '')) filter (where nullif(btrim(d.cpf), '') is not null) cpfs
  from sources s join public.clientes d on d.id=s.source_id
  group by s.keep_id
)
update public.clientes keep set
  telefone=coalesce(nullif(btrim(keep.telefone),''),merged.telefone),
  email=coalesce(nullif(btrim(keep.email),''),merged.email),
  cpf=coalesce(nullif(btrim(keep.cpf),''),merged.cpf),
  cpf_normalizado=coalesce(nullif(btrim(keep.cpf_normalizado),''),merged.cpf_normalizado),
  cep=coalesce(nullif(btrim(keep.cep),''),merged.cep),
  endereco=coalesce(nullif(btrim(keep.endereco),''),merged.endereco),
  numero=coalesce(nullif(btrim(keep.numero),''),merged.numero),
  cidade=coalesce(nullif(btrim(keep.cidade),''),merged.cidade),
  uf=coalesce(nullif(btrim(keep.uf),''),merged.uf),
  complemento=coalesce(nullif(btrim(keep.complemento),''),merged.complemento),
  observacoes=concat_ws(E'\\n',
    nullif(btrim(keep.observacoes),''),
    nullif(merged.observacoes,''),
    case when cardinality(merged.telefones)>1 then 'Telefones encontrados nos cadastros consolidados: '||array_to_string(merged.telefones,' / ') end,
    case when cardinality(merged.emails)>1 then 'E-mails encontrados nos cadastros consolidados: '||array_to_string(merged.emails,' / ') end,
    case when cardinality(merged.cpfs)>1 then 'CPFs encontrados nos cadastros consolidados: '||array_to_string(merged.cpfs,' / ') end
  )
from merged
where keep.id=merged.keep_id;

update public.clientes c set mesclado_com_id=m.keep_id,mesclado_em=now()
from _vertice_cliente_merge m where c.id=m.old_id;

-- Vincula orçamentos antigos ao cliente quando CPF/telefone identifica um único cadastro.
update public.orcamentos o
set cliente_id=(
  select min(c.id)
  from public.clientes c
  where c.empresa_id=o.empresa_id and c.mesclado_com_id is null
    and (
      (length(regexp_replace(coalesce(o.cliente_cpf,''),'[^0-9]','','g'))=11
       and regexp_replace(coalesce(c.cpf,''),'[^0-9]','','g')=regexp_replace(coalesce(o.cliente_cpf,''),'[^0-9]','','g'))
      or
      (length(regexp_replace(coalesce(o.cliente_telefone,''),'[^0-9]','','g'))>=10
       and regexp_replace(coalesce(c.telefone,''),'[^0-9]','','g')=regexp_replace(coalesce(o.cliente_telefone,''),'[^0-9]','','g'))
    )
  having count(*)=1
)
where o.cliente_id is null
  and exists (
    select 1 from public.clientes c
    where c.empresa_id=o.empresa_id and c.mesclado_com_id is null
      and (
        (length(regexp_replace(coalesce(o.cliente_cpf,''),'[^0-9]','','g'))=11
         and regexp_replace(coalesce(c.cpf,''),'[^0-9]','','g')=regexp_replace(coalesce(o.cliente_cpf,''),'[^0-9]','','g'))
        or
        (length(regexp_replace(coalesce(o.cliente_telefone,''),'[^0-9]','','g'))>=10
         and regexp_replace(coalesce(c.telefone,''),'[^0-9]','','g')=regexp_replace(coalesce(o.cliente_telefone,''),'[^0-9]','','g'))
      )
    group by c.empresa_id having count(*)=1
  );

-- E-mail também é uma identidade forte quando corresponde a um único cadastro.
update public.orcamentos o set cliente_id=(
  select min(c.id) from public.clientes c
  where c.empresa_id=o.empresa_id and c.mesclado_com_id is null
    and lower(trim(coalesce(c.email,'')))=lower(trim(coalesce(o.cliente_email,'')))
  having count(*)=1
)
where o.cliente_id is null and nullif(trim(coalesce(o.cliente_email,'')),'') is not null
  and (select count(*) from public.clientes c
       where c.empresa_id=o.empresa_id and c.mesclado_com_id is null
         and lower(trim(coalesce(c.email,'')))=lower(trim(coalesce(o.cliente_email,''))))=1;

-- Sem CPF/telefone correspondente: vincula pelo nome somente quando houver um único resultado na empresa.
update public.orcamentos o set cliente_id=(
  select min(c.id) from public.clientes c
  where c.empresa_id=o.empresa_id and c.mesclado_com_id is null
    and lower(trim(c.nome))=lower(trim(coalesce(o.cliente_nome,o.cliente_nome_avulso,'')))
  having count(*)=1
)
where o.cliente_id is null
  and nullif(trim(coalesce(o.cliente_nome,o.cliente_nome_avulso,'')),'') is not null
  and (select count(*) from public.clientes c
       where c.empresa_id=o.empresa_id and c.mesclado_com_id is null
         and lower(trim(c.nome))=lower(trim(coalesce(o.cliente_nome,o.cliente_nome_avulso,''))))=1;

-- Liga leads aos clientes por nome + telefone quando a combinação for única.
update public.crm_leads l set cliente_id=(
  select min(c.id) from public.clientes c
  where c.empresa_id=l.empresa_id and c.mesclado_com_id is null
    and lower(trim(c.nome))=lower(trim(l.nome))
    and regexp_replace(coalesce(c.telefone,''),'[^0-9]','','g')=regexp_replace(coalesce(l.telefone,''),'[^0-9]','','g')
  having count(*)=1
)
where l.cliente_id is null and nullif(regexp_replace(coalesce(l.telefone,''),'[^0-9]','','g'),'') is not null
  and (select count(*) from public.clientes c
       where c.empresa_id=l.empresa_id and c.mesclado_com_id is null
         and lower(trim(c.nome))=lower(trim(l.nome))
         and regexp_replace(coalesce(c.telefone,''),'[^0-9]','','g')=regexp_replace(coalesce(l.telefone,''),'[^0-9]','','g'))=1;

update public.crm_tarefas t set cliente_id=l.cliente_id
from public.crm_leads l where t.lead_id=l.id and t.cliente_id is null and l.cliente_id is not null;
update public.crm_interacoes i set cliente_id=l.cliente_id
from public.crm_leads l where i.lead_id=l.id and i.cliente_id is null and l.cliente_id is not null;

-- Todos os clientes existentes recebem CLI-00100 em diante.
with numbered as (
  select id, 'CLI-'||lpad(nextval('public.clientes_codigo_seq')::text,5,'0') codigo
  from public.clientes where codigo is null and mesclado_com_id is null order by criado_em,id
)
update public.clientes c set codigo=n.codigo from numbered n where c.id=n.id;

create or replace function public.atribuir_codigo_cliente_vertice()
returns trigger language plpgsql security definer set search_path=public as $fn$
begin
  if new.codigo is null or btrim(new.codigo)='' then
    new.codigo := 'CLI-'||lpad(nextval('public.clientes_codigo_seq')::text,5,'0');
  end if;
  return new;
end;
$fn$;
revoke execute on function public.atribuir_codigo_cliente_vertice() from public, anon, authenticated;
drop trigger if exists clientes_codigo_automatico on public.clientes;
create trigger clientes_codigo_automatico
before insert on public.clientes
for each row execute function public.atribuir_codigo_cliente_vertice();

-- O histórico de aplicação é registrado pelo próprio Supabase CLI.\n\ncommit;
