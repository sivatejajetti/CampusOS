import { BarChart3 } from 'lucide-react';
import { DashboardShell } from '@/components/dashboard/dashboard-shell';
import { SectionPlaceholder } from '@/components/dashboard/section-placeholder';

export default function AnalyticsPage() {
  return (
    <DashboardShell title="Analytics">
      <SectionPlaceholder
        title="Analytics"
        description="Review attendance rates, event turnout, club engagement, and campus participation trends."
        emptyTitle="No analytics reports yet"
        emptyDescription="Engagement summaries, club activity comparisons, turnout metrics, and exportable CSV reports will be available here."
        icon={BarChart3}
      />
    </DashboardShell>
  );
}
