import type { ComponentType } from 'react';
import { Badge } from '@/components/ui/badge';
import { Card, CardContent } from '@/components/ui/card';

interface SectionPlaceholderProps {
  title: string;
  description: string;
  emptyTitle: string;
  emptyDescription: string;
  icon: ComponentType<{ className?: string }>;
}

export function SectionPlaceholder({
  title,
  description,
  emptyTitle,
  emptyDescription,
  icon: Icon,
}: SectionPlaceholderProps) {
  return (
    <div className="space-y-6">
      <section className="flex flex-col justify-between gap-4 sm:flex-row sm:items-end">
        <div>
          <h2 className="text-2xl font-semibold tracking-tight text-slate-900 sm:text-3xl">
            {title}
          </h2>
          <p className="mt-1.5 text-sm text-slate-600">{description}</p>
        </div>
        <Badge variant="outline" className="w-fit shrink-0 py-1">
          Coming soon
        </Badge>
      </section>

      <Card>
        <CardContent className="flex flex-col items-center justify-center px-6 py-16 text-center sm:py-20">
          <div className="flex h-12 w-12 items-center justify-center rounded-xl bg-indigo-50 text-indigo-600">
            <Icon className="h-6 w-6" aria-hidden="true" />
          </div>
          <h3 className="mt-4 text-base font-semibold tracking-tight text-slate-900">
            {emptyTitle}
          </h3>
          <p className="mt-2 max-w-md text-sm leading-relaxed text-slate-500">
            {emptyDescription}
          </p>
        </CardContent>
      </Card>
    </div>
  );
}
