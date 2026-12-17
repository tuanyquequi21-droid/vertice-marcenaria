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

-- Identifica duplicidades inequívocas: mesmo CPF; ou mesmo telefone E mesmo nome.
-- Mantém o cadastro mais antigo como principal e redireciona os demais sem apagar dados.
create temporary table _vertice_cliente_merge(old_id bigint primary key, keep_id bigint not null) on commit drop;
insert into _vertice_cliente_merge(old_id,keep_id)
with base as (
  select id,empresa_id,criado_em,
    nullif(regexp_replace(coalesce(cpf,''),'[^0-9]','','g'),'') cpf_digits,
    nullif(regexp_replace(coalesce(telefone,''),'[^0-9]','','g'),'') tel_digits,
    lower(trim(coalesce(email,''))) email_norm,
    lower(regexp_replace(trim(coalesce(nome,'')),'[[:space:]]+',' ','g')) nome_norm
  from public.clientes
  where mesclado_com_id is null
), ranked as (
  select id, first_value(id) over (
    partition by empresa_id,
      case when length(cpf_digits)=11 then 'cpf:'||cpf_digits
           when email_norm<>'' then 'email:'||email_norm
           when length(tel_digits)>=10 then 'tel:'||tel_digits||'|nome:'||nome_norm end
    order by criado_em,id
  ) keep_id,
  count(*) over (
    partition by empresa_id,
      case when length(cpf_digits)=11 then 'cpf:'||cpf_digits
           when length(tel_digits)>=10 then 'tel:'||tel_digits||'|nome:'||nome_norm end
  ) qtd
  from base
  where length(cpf_digits)=11 or email_norm<>'' or (length(tel_digits)>=10 and nome_norm<>'')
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

update public.clientes keep set
  telefone=coalesce(nullif(keep.telefone,''),dup.telefone),
  email=coalesce(nullif(keep.email,''),dup.email),
  cpf=coalesce(nullif(keep.cpf,''),dup.cpf),
  cpf_normalizado=coalesce(nullif(keep.cpf_normalizado,''),dup.cpf_normalizado),
  cep=coalesce(nullif(keep.cep,''),dup.cep),
  endereco=coalesce(nullif(keep.endereco,''),dup.endereco),
  numero=coalesce(nullif(keep.numero,''),dup.numero),
  cidade=coalesce(nullif(keep.cidade,''),dup.cidade),
  uf=coalesce(nullif(keep.uf,''),dup.uf),
  complemento=coalesce(nullif(keep.complemento,''),dup.complemento),
  observacoes=coalesce(nullif(keep.observacoes,''),dup.observacoes)
from public.clientes dup
join _vertice_cliente_merge m on m.old_id=dup.id
where keep.id=m.keep_id;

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
  from public.clientes where codigo is null order by criado_em,id
)
update public.clientes c set codigo=n.codigo from numbered n where c.id=n.id;

create or replace function public.atribuir_codigo_cliente_vertice()
returns trigger language plpgsql security definer set search_path=public as $
begin
  if new.codigo is null or btrim(new.codigo)='' then
    new.codigo := 'CLI-'||lpad(nextval('public.clientes_codigo_seq')::text,5,'0');
  end if;
  return new;
end;
$$;
drop trigger if exists clientes_codigo_automatico on public.clientes;
create trigger clientes_codigo_automatico
before insert on public.clientes
for each row execute function public.atribuir_codigo_cliente_vertice();

insert into public.sistema_migrations(versao,descricao)
values ('18-clientes-codigo-vinculo-aprovacao','Códigos sequenciais, consolidação não destrutiva, vínculo de orçamentos e rastreio de aprovação')
on conflict(versao) do nothing;

commit;
