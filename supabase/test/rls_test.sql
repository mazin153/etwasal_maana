\set ON_ERROR_STOP on
\set A '''00000000-0000-0000-0000-00000000000a'''
\set B '''00000000-0000-0000-0000-00000000000b'''
\set C '''00000000-0000-0000-0000-00000000000c'''
insert into auth.users values (:A,'a@example.test'),(:B,'b@example.test'),(:C,'c@example.test');
create function public.must_fail(q text) returns text language plpgsql as $$
begin begin execute q; exception when others then return 'ok'; end; raise exception 'SHOULD FAIL: %', q; end $$;
create function public.must(c boolean, n text) returns text language plpgsql as $$
begin if c is not true then raise exception 'FAILED: %', n; end if; return 'ok ' || n; end $$;
grant execute on function public.must_fail(text), public.must(boolean,text) to authenticated, anon;
set role authenticated;
set test.uid = :A; insert into profiles(id,display_name,username) values (:A,'A','user_a');
set test.uid = :B; insert into profiles(id,display_name,username) values (:B,'B','user_b');
set test.uid = :C; insert into profiles(id,display_name,username) values (:C,'C','user_c');
select must_fail($$insert into profiles(id,display_name,username) values (gen_random_uuid(),'x','xxx')$$);
set test.uid = :A;
select must((select count(*) from profiles) = 1, 'strangers hidden');
select must((select count(*) from find_users('user_')) = 2, 'username search');
select must((select count(*) from find_users('B@example.test')) = 1, 'email search');
select must((select count(*) from find_users('%%%')) = 0, 'no wildcard');
select start_direct(:B) as chat \gset
select must(start_direct(:B) = :'chat', 'one direct chat');
insert into messages(conversation_id,sender_id,body) values (:'chat', :A, 'hello');
select must_fail(format($$insert into messages(conversation_id,sender_id,body) values (%L,%L,'spoof')$$, :'chat', :B));
select must_fail(format($$insert into messages(conversation_id,sender_id,body,created_at) values (%L,%L,'t',now())$$, :'chat', :A));
select must_fail($$update conversation_members set role='owner'$$);
set test.uid = :C;
select must((select count(*) from messages) = 0, 'outsider sees no messages');
select must((select count(*) from conversations) = 0, 'outsider sees no chats');
select must_fail(format($$insert into messages(conversation_id,sender_id,body) values (%L,%L,'x')$$, :'chat', :C));
set test.topic = 'typing:00000000-0000-0000-0000-000000000000';
set test.uid = :B;
select must((select unread from my_chats()) = 1, 'unread');
select mark_delivered(); select mark_read(:'chat');
select must((select unread from my_chats()) = 0, 'read');
update messages set body = 'hack';
select must((select body from messages) = 'hello', 'cannot edit others');
set test.uid = :A;
update messages set body = 'edited';
select must((select edited_at is not null from messages), 'edit');
update messages set deleted_at = now();
select must((select body = '' from messages), 'delete wipes body');
select must_fail($$update messages set body = 'again'$$);
insert into reports(reporter_id,reported_id,reason) values (:A, :B, 'spam');
update reports set status = 'resolved';
select must((select status from reports) = 'open', 'non-admin cannot resolve');
set test.uid = :B; insert into blocks values (:B, :A);
set test.uid = :A;
select must_fail(format($$insert into messages(conversation_id,sender_id,body) values (%L,%L,'x')$$, :'chat', :A));
select must((select count(*) from find_users('user_b')) = 0, 'blocker hidden from search');
reset role; set role anon;
select must_fail('select * from messages');
select must_fail('select my_chats()');
