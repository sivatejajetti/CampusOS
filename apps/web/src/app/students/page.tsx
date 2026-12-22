import { GraduationCap } from 'lucide-react';
import { DashboardShell } from '@/components/dashboard/dashboard-shell';
import { SectionPlaceholder } from '@/components/dashboard/section-placeholder';

export default function StudentsPage() {
  return (
    <DashboardShell title="Students">
      <SectionPlaceholder
        title="Students"
        description="Manage enrolled campus members, institutional email verification, and participation history."
        emptyTitle="No student directory data yet"
        emptyDescription="Verified student rosters, enrollment invite links, and event attendance histories will be available here."
        icon={GraduationCap}
      />
    </DashboardShell>
  );
}
