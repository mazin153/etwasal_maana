reset role; delete from public.blocks; set role authenticated;
set test.uid = :A;
select create_group('الشلة', array[:B::uuid, :B::uuid]) as g \gset
select must((select count(*) from conversation_members where conversation_id = :'g') = 2, 'group created, no duplicates');
select must(group_role(:'g') = 'owner', 'creator is owner');
select must((select count(*) from my_chats() where type = 'group' and display_name = 'الشلة') = 1, 'group in chat list');
select must_fail($$select create_group('   ', array[]::uuid[])$$);
insert into messages(conversation_id,sender_id,body) values (:'g', :A, 'hi group');
select must_fail(format($$insert into messages(conversation_id,sender_id,body,kind) values (%L,%L,'fake','poll')$$, :'g', :A));
set test.uid = :C;
select must((select count(*) from messages where conversation_id = :'g') = 0, 'outsider sees nothing');
select must_fail(format($$select add_members(%L, array[%L::uuid])$$, :'g', :C));
select must_fail(format($$select leave_group(%L)$$, :'g'));
set test.uid = :B;
select must((select count(*) from messages where conversation_id = :'g') = 1, 'member reads');
select must_fail(format($$select add_members(%L, array[%L::uuid])$$, :'g', :C));
select must_fail(format($$select remove_member(%L, %L)$$, :'g', :A));
select must_fail(format($$select set_member_role(%L, %L, 'admin')$$, :'g', :B));
select must_fail(format($$select update_group(%L, 'x', null)$$, :'g'));
set test.uid = :A;
select must(add_members(:'g', array[:C::uuid]) = 1, 'owner adds member');
select must(add_members(:'g', array[:C::uuid]) = 0, 'no duplicate add');
select set_member_role(:'g', :B, 'admin');
set test.uid = :B;
select must(add_members(:'g', array[]::uuid[]) = 0, 'admin may add');
select must_fail(format($$select remove_member(%L, %L)$$, :'g', :A));
select must_fail(format($$select set_member_role(%L, %L, 'member')$$, :'g', :C));
select update_group(:'g', 'الشلة الجديدة', 'وصف');
select must((select title from conversations where id = :'g') = 'الشلة الجديدة', 'admin renames');
-- polls
select create_poll(:'g', 'نلعب؟', array['نعم', 'لا', ' '], false) as pm \gset
select must((select count(*) from poll_options) = 2, 'blank option dropped');
select must_fail(format($$select create_poll(%L, 'x', array['a'], false)$$, :'g'));
select must_fail(format($$select create_poll(%L, 'x', array['a','b'], false)$$, :'chat'));
select id as pid from polls limit 1 \gset
select id as o1 from poll_options where label = 'نعم' \gset
select id as o2 from poll_options where label = 'لا' \gset
select vote_poll(:'pid', :'o1', true);
select vote_poll(:'pid', :'o2', true);
select must((select count(*) from poll_votes) = 1 and (select option_id from poll_votes) = :'o2', 'single choice replaces vote');
set test.uid = :C;
select vote_poll(:'pid', :'o1', true);
select must((select count(*) from poll_votes) = 2, 'members see all votes');
select must_fail(format($$insert into poll_votes values (%L,%L,%L)$$, :'pid', :'o1', :B));
set test.uid = :C; select leave_group(:'g');
select must((select count(*) from poll_options) = 0 and (select count(*) from poll_votes) = 0, 'left member cannot see poll');
reset role; select must((select count(*) from poll_votes) = 2, 'votes remain after leaving'); set role authenticated;
set test.uid = :A;
select must_fail(format($$select remove_member(%L, %L)$$, :'g', :A));
select leave_group(:'g');
select must(group_role(:'g') = '', 'owner left');
set test.uid = :B;
select must((select role from conversation_members where conversation_id = :'g' and user_id = :B) = 'owner', 'admin became owner');
select leave_group(:'g');
select must((select count(*) from conversations where id = :'g') = 0, 'empty group deleted');
reset role; set role anon;
select must_fail($$select create_group('x', array[]::uuid[])$$);
