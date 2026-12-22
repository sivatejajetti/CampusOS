import { Settings } from 'lucide-react';
import { DashboardShell } from '@/components/dashboard/dashboard-shell';
import { SectionPlaceholder } from '@/components/dashboard/section-placeholder';

export default function SettingsPage() {
  return (
    <DashboardShell title="Settings">
      <SectionPlaceholder
        title="Settings"
        description="Configure campus branding, verified email domains, access roles, and workspace preferences."
        emptyTitle="No workspace settings configured yet"
        emptyDescription="College branding, allowed institutional email domains, admin role management, and notification preferences will be available here."
        icon={Settings}
      />
    </DashboardShell>
  );
}
