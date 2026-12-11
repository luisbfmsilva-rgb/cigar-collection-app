-- Long Ash — proposed points program. NOT run automatically: review the numbers, then run this once to turn it on.
-- You can change every value later in the app (Admin > Points) without touching SQL.

-- Points per action (+ daily cap per user, New York time)
update public.point_rules set points = 50, daily_cap = 5, active = true where action = 'cigar_added'; -- paid when the cigar is approved
update public.point_rules set points = 10, daily_cap = 3, active = true where action = 'post';
update public.point_rules set points = 5,  daily_cap = 5, active = true where action = 'checkin';

-- Shop: 1 month of Pro
update public.rewards set cost_points = 1500, active = true where kind = 'pro_months' and months = 1;

-- Shop: exclusive badges (cheap -> rare)
update public.rewards set cost_points = 500,  active = true where badge_code = 'golden_band';
update public.rewards set cost_points = 800,  active = true where badge_code = 'ember';
update public.rewards set cost_points = 1200, active = true where badge_code = 'long_ash';
update public.rewards set cost_points = 3000, active = true where badge_code = 'baron';

-- "Founder" badge for everyone who is already in the app (alpha testers). Never sold.
insert into public.user_badges (user_id, badge_code)
select id, 'founder' from public.profiles on conflict do nothing;
