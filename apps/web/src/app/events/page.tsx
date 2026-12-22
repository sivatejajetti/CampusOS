import { CalendarDays } from 'lucide-react';
import { DashboardShell } from '@/components/dashboard/dashboard-shell';
import { SectionPlaceholder } from '@/components/dashboard/section-placeholder';

export default function EventsPage() {
  return (
    <DashboardShell title="Events">
      <SectionPlaceholder
        title="Events"
        description="Create, publish, and manage campus workshops, hackathons, seminars, and cultural fests."
        emptyTitle="No events configured yet"
        emptyDescription="Event discovery, registration capacity tracking, attendee rosters, and QR gate check-in workflows will be available here."
        icon={CalendarDays}
      />
    </DashboardShell>
  );
}
