import 'reflect-metadata';
import { NestFactory } from '@nestjs/core';
import { AppModule } from './app.module';

async function bootstrap(): Promise<void> {
  const app = await NestFactory.create(AppModule);
  const port = Number(process.env.API_PORT ?? 4000);
  const allowedOrigin = process.env.APP_URL ?? 'http://localhost:3000';

  app.enableCors({
    origin: allowedOrigin,
    credentials: true,
  });

  app.enableShutdownHooks();

  await app.listen(port);
}

void bootstrap();
