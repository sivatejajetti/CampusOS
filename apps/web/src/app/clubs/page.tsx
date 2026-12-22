import { Users } from 'lucide-react';
import { DashboardShell } from '@/components/dashboard/dashboard-shell';
import { SectionPlaceholder } from '@/components/dashboard/section-placeholder';

export default function ClubsPage() {
  return (
    <DashboardShell title="Clubs">
      <SectionPlaceholder
        title="Clubs"
        description="Organize student clubs, societies, and departmental groups across your campus."
        emptyTitle="No clubs added yet"
        emptyDescription="Club directories, member rosters, department tags, and club-level organizer role assignments will be available here."
        icon={Users}
      />
    </DashboardShell>
  );
}
