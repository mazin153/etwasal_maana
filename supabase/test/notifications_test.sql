reset role;
insert into notifications(user_id, conversation_id, message_id, title, body)
  select :B, conversation_id, id, 'A', 'hi' from messages limit 1;
set role authenticated; set test.uid = :B;
select must((select count(*) from notifications) = 1, 'sees own notification');
set test.uid = :A;
select must((select count(*) from notifications) = 0, 'cannot see others');
delete from notifications;
reset role;
select must((select count(*) from notifications) = 1, 'cannot delete others');
select must_fail($$set role authenticated; insert into notifications(user_id,conversation_id,message_id,title,body) select user_id,conversation_id,message_id,'x','y' from notifications$$);
reset role; update messages set body = body where false;
insert into messages(id,conversation_id,sender_id,body) select gen_random_uuid(), conversation_id, sender_id, 'n' from messages limit 1;
insert into notifications(user_id, conversation_id, message_id, title, body)
  select :B, conversation_id, id, 'A', 'secret' from messages where body = 'n';
update messages set deleted_at = now() where body = 'n';
select must((select count(*) from notifications where body = 'secret') = 0, 'delete removes notification text');
