import { Module } from '@nestjs/common';
import { KnowledgeModule } from '../knowledge/knowledge.module';
import { AiController } from './ai.controller';
import { AiService } from './ai.service';
import { OllamaModule } from './ollama.module';

@Module({
  imports: [OllamaModule, KnowledgeModule],
  controllers: [AiController],
  providers: [AiService],
})
export class AiModule {}
