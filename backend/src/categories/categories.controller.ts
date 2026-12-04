import { Controller, Get, UseGuards, Req } from '@nestjs/common';
import { ApiTags, ApiBearerAuth, ApiOperation } from '@nestjs/swagger';
import { CategoriesService } from './categories.service';
import { JwtAuthGuard } from '../auth/guards/jwt-auth.guard';
import { HouseholdGuard } from '../auth/guards/household.guard';
import { HouseholdWriteGuard } from '../auth/guards/household-write.guard';

@ApiTags('categories')
@ApiBearerAuth()
@UseGuards(JwtAuthGuard, HouseholdGuard, HouseholdWriteGuard)
@Controller('categories')
export class CategoriesController {
  constructor(private readonly categoriesService: CategoriesService) {}

  @Get()
  @ApiOperation({ summary: 'Get all categories for the household' })
  findAll(@Req() req: any) {
    return this.categoriesService.findAll(req.user.householdId);
  }
}
