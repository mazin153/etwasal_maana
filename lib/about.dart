import 'package:flutter/material.dart';

import 'common.dart';

class AboutAppPage extends StatelessWidget {
  const AboutAppPage({super.key});

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final teal = Theme.of(context).colorScheme.primary;
    return Scaffold(
      appBar: AppBar(
        title: Text(context.t('عن التطبيق والمطور', 'About the app & developer')),
      ),
      body: Centered(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 36),
          children: [
            const SizedBox(height: 8),
            Center(
              child: Container(
                width: 112,
                height: 112,
                decoration: BoxDecoration(
                  color: teal.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(30),
                ),
                padding: const EdgeInsets.all(10),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(23),
                  child: Image.asset('assets/branding/app_icon.png', fit: BoxFit.cover),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'تواصل معانا',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 6),
            Text(
              context.t('أقرب .. أسهل .. أمتع', 'Closer .. Easier .. Better'),
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyLarge?.copyWith(color: Theme.of(context).colorScheme.secondary),
            ),
            const SizedBox(height: 20),
            Center(
              child: Chip(
                avatar: Icon(Icons.verified_outlined, size: 18, color: teal),
                label: const Text('الإصدار 1.5.0'),
                side: BorderSide(color: teal.withValues(alpha: 0.25)),
              ),
            ),
            const SizedBox(height: 28),
            Card(
              elevation: 0,
              color: dark ? Theme.of(context).colorScheme.surfaceContainerHighest : const Color(0xFFEAF8F6),
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  children: [
                    ClipOval(
                      child: Image.asset(
                        'assets/images/developer_mazen.png',
                        width: 124,
                        height: 124,
                        fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) => CircleAvatar(
                          radius: 62,
                          backgroundColor: teal.withValues(alpha: 0.15),
                          child: Icon(Icons.person, size: 64, color: teal),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      context.t('المطور', 'Developer'),
                      style: Theme.of(context).textTheme.labelLarge?.copyWith(color: Theme.of(context).colorScheme.secondary),
                    ),
                    const SizedBox(height: 4),
                    Text('مازن محمد', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold)),
                    const SizedBox(height: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                      decoration: BoxDecoration(color: teal.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(30)),
                      child: Text('MAZEN TECH', style: TextStyle(color: teal, fontWeight: FontWeight.bold, letterSpacing: 1.2)),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      context.t(
                        'مازن محمد، مبرمج وطالب جامعي مهتم بالذكاء الاصطناعي والروبوتات. بنيت "اتواصل معانا" ليكون تطبيق مراسلة بسيطاً وسريعاً يجعل التواصل أسهل وأكثر قرباً.',
                        'Mazen Mohammed, a programmer and university student interested in AI and robotics. I built "Etwasal Maana" as a simple, fast messaging app that makes staying in touch easier.',
                      ),
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(height: 1.7),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 22),
            ListTile(
              leading: Icon(Icons.info_outline, color: teal),
              title: Text(context.t('عن التطبيق', 'About the app')),
              subtitle: Text(context.t('تواصل معانا تطبيق للمراسلة والتواصل مع الأصدقاء.', 'A messaging app to stay in touch with friends.')),
            ),
            const Divider(height: 8),
            ListTile(
              leading: Icon(Icons.code, color: teal),
              title: Text(context.t('تطوير', 'Developed by')),
              subtitle: const Text('MAZEN TECH'),
            ),
            const SizedBox(height: 18),
            Text(
              '© MAZEN TECH',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.labelMedium?.copyWith(color: Theme.of(context).colorScheme.secondary),
            ),
            const SizedBox(height: 4),
            Text(
              context.t('جميع الحقوق محفوظة', 'All rights reserved'),
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(color: Theme.of(context).colorScheme.secondary),
            ),
          ],
        ),
      ),
    );
  }
}
